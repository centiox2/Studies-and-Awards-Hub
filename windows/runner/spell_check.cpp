#include "spell_check.h"

#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <spellcheck.h>
#include <windows.h>
#include <wrl/client.h>

#include <map>
#include <string>

using Microsoft::WRL::ComPtr;

namespace {

std::wstring Widen(const std::string& s) {
  if (s.empty()) return std::wstring();
  int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(),
                                static_cast<int>(s.size()), nullptr, 0);
  std::wstring out(n, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                        out.data(), n);
  return out;
}

std::string Narrow(const wchar_t* s) {
  if (s == nullptr || *s == L'\0') return std::string();
  int n = ::WideCharToMultiByte(CP_UTF8, 0, s, -1, nullptr, 0, nullptr,
                                nullptr);
  std::string out(n > 0 ? n - 1 : 0, '\0');
  if (n > 1) {
    ::WideCharToMultiByte(CP_UTF8, 0, s, -1, out.data(), n, nullptr, nullptr);
  }
  return out;
}

// One checker per language, made the first time it's asked for.
ComPtr<ISpellChecker> CheckerFor(const std::wstring& language) {
  static std::map<std::wstring, ComPtr<ISpellChecker>> checkers;
  auto found = checkers.find(language);
  if (found != checkers.end()) return found->second;
  ComPtr<ISpellChecker> checker;
  ComPtr<ISpellCheckerFactory> factory;
  if (SUCCEEDED(::CoCreateInstance(__uuidof(SpellCheckerFactory), nullptr,
                                   CLSCTX_INPROC_SERVER,
                                   IID_PPV_ARGS(&factory)))) {
    BOOL supported = FALSE;
    if (SUCCEEDED(factory->IsSupported(language.c_str(), &supported)) &&
        supported) {
      factory->CreateSpellChecker(language.c_str(), &checker);
    }
  }
  checkers[language] = checker;
  return checker;
}

const std::string* StringArg(const flutter::EncodableMap& args,
                             const char* name) {
  auto it = args.find(flutter::EncodableValue(name));
  if (it == args.end()) return nullptr;
  return std::get_if<std::string>(&it->second);
}

}  // namespace

SpellCheckChannel::SpellCheckChannel(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "sahub/spell", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (args == nullptr) {
          result->Error("bad_args", "Expected a map");
          return;
        }
        const std::string* lang = StringArg(*args, "language");
        std::wstring language = Widen(lang ? *lang : std::string("en-US"));
        ComPtr<ISpellChecker> checker = CheckerFor(language);
        // A language Windows has no checker for: English.
        if (!checker && language != L"en-US") checker = CheckerFor(L"en-US");
        if (call.method_name() == "available") {
          result->Success(flutter::EncodableValue(checker != nullptr));
          return;
        }
        if (call.method_name() != "check") {
          result->NotImplemented();
          return;
        }
        flutter::EncodableList found;
        const std::string* text = StringArg(*args, "text");
        if (checker == nullptr || text == nullptr || text->empty()) {
          result->Success(flutter::EncodableValue(found));
          return;
        }
        std::wstring wide = Widen(*text);
        ComPtr<IEnumSpellingError> errors;
        if (FAILED(checker->Check(wide.c_str(), &errors)) || !errors) {
          result->Success(flutter::EncodableValue(found));
          return;
        }
        ComPtr<ISpellingError> error;
        while (errors->Next(&error) == S_OK && found.size() < 200) {
          ULONG start = 0, length = 0;
          error->get_StartIndex(&start);
          error->get_Length(&length);
          CORRECTIVE_ACTION action = CORRECTIVE_ACTION_NONE;
          error->get_CorrectiveAction(&action);
          flutter::EncodableList suggestions;
          if (action == CORRECTIVE_ACTION_GET_SUGGESTIONS ||
              action == CORRECTIVE_ACTION_REPLACE) {
            std::wstring word = wide.substr(start, length);
            ComPtr<IEnumString> words;
            if (SUCCEEDED(checker->Suggest(word.c_str(), &words)) && words) {
              LPOLESTR s = nullptr;
              while (suggestions.size() < 5 && words->Next(1, &s, nullptr) == S_OK) {
                suggestions.push_back(flutter::EncodableValue(Narrow(s)));
                ::CoTaskMemFree(s);
              }
            }
          }
          if (action != CORRECTIVE_ACTION_NONE) {
            flutter::EncodableMap item;
            item[flutter::EncodableValue("start")] =
                flutter::EncodableValue(static_cast<int>(start));
            item[flutter::EncodableValue("end")] =
                flutter::EncodableValue(static_cast<int>(start + length));
            item[flutter::EncodableValue("suggestions")] =
                flutter::EncodableValue(suggestions);
            found.push_back(flutter::EncodableValue(item));
          }
          error.Reset();
        }
        result->Success(flutter::EncodableValue(found));
      });
}

SpellCheckChannel::~SpellCheckChannel() = default;
