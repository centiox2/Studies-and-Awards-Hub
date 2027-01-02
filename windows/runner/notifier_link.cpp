#include "notifier_link.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <wincred.h>

#include <cstdint>
#include <optional>

#include "../notifier/shared.h"
#include "utils.h"

namespace {

bool Running() {
  const HANDLE h = ::OpenMutexW(SYNCHRONIZE, FALSE, notifier::kMutex);
  if (h == nullptr) {
    return false;
  }
  ::CloseHandle(h);
  return true;
}

void Signal(const wchar_t* name) {
  const HANDLE event = ::OpenEventW(EVENT_MODIFY_STATE, FALSE, name);
  if (event != nullptr) {
    ::SetEvent(event);
    ::CloseHandle(event);
  }
}

// One that's already there looks again instead.
bool Start() {
  const std::wstring program = NotifierLink::Program();
  std::wstring command = L"\"" + program + L"\"";
  STARTUPINFOW how = {};
  how.cb = sizeof(how);
  PROCESS_INFORMATION made = {};
  if (!::CreateProcessW(program.c_str(), command.data(), nullptr, nullptr,
                        FALSE, 0, nullptr, nullptr, &how, &made)) {
    return false;
  }
  ::CloseHandle(made.hThread);
  ::CloseHandle(made.hProcess);
  return true;
}

// The account it was given, as Dart wrote it.
bool Keep(const std::string& json) {
  CREDENTIALW one = {};
  one.Type = CRED_TYPE_GENERIC;
  one.TargetName = const_cast<wchar_t*>(notifier::kCredential);
  one.UserName = const_cast<wchar_t*>(L"S&A Hub");
  one.CredentialBlobSize = static_cast<DWORD>(json.size());
  one.CredentialBlob =
      reinterpret_cast<LPBYTE>(const_cast<char*>(json.data()));
  // Stays on this computer, for this person's Windows account.
  one.Persist = CRED_PERSIST_LOCAL_MACHINE;
  return ::CredWriteW(&one, 0) == TRUE;
}

bool Kept() {
  PCREDENTIALW saved = nullptr;
  if (!::CredReadW(notifier::kCredential, CRED_TYPE_GENERIC, 0, &saved)) {
    return false;
  }
  ::SecureZeroMemory(saved->CredentialBlob, saved->CredentialBlobSize);
  ::CredFree(saved);
  return true;
}

std::optional<int64_t> Number(const wchar_t* name) {
  uint64_t value = 0;
  DWORD size = sizeof(value);
  if (::RegGetValueW(HKEY_CURRENT_USER, notifier::kStateKey, name,
                     RRF_RT_REG_QWORD, nullptr, &value,
                     &size) != ERROR_SUCCESS) {
    return std::nullopt;
  }
  return static_cast<int64_t>(value);
}

std::string Status() {
  wchar_t value[128] = {};
  DWORD size = sizeof(value);
  if (::RegGetValueW(HKEY_CURRENT_USER, notifier::kStateKey, notifier::kStatus,
                     RRF_RT_REG_SZ, nullptr, value, &size) != ERROR_SUCCESS) {
    return "";
  }
  return Utf8FromUtf16(value);
}

// Dart sends small numbers as 32 bits.
std::optional<int64_t> Whole(const flutter::EncodableValue* value) {
  if (value == nullptr) {
    return std::nullopt;
  }
  // (Not "small": a Windows header makes that word another one.)
  if (const auto* narrow = std::get_if<int32_t>(value)) {
    return *narrow;
  }
  if (const auto* wide = std::get_if<int64_t>(value)) {
    return *wide;
  }
  return std::nullopt;
}

}  // namespace

std::wstring NotifierLink::Program() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return L"";
  }
  std::wstring program(path, length);
  program.resize(program.find_last_of(L'\\') + 1);
  return program + notifier::kProgram;
}

NotifierLink::NotifierLink(flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "sahub/notifier",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const std::string& method = call.method_name();
        if (method == "keep") {
          const auto* json = std::get_if<std::string>(call.arguments());
          if (json == nullptr ||
              json->size() > CRED_MAX_CREDENTIAL_BLOB_SIZE || !Keep(*json)) {
            result->Error("not_kept");
            return;
          }
          result->Success(flutter::EncodableValue(Start()));
        } else if (method == "start") {
          result->Success(flutter::EncodableValue(Kept() && Start()));
        } else if (method == "restart") {
          Signal(notifier::kStopEvent);
          const HANDLE running =
              ::OpenMutexW(SYNCHRONIZE, FALSE, notifier::kMutex);
          if (running != nullptr) {
            if (::WaitForSingleObject(running, 3000) != WAIT_TIMEOUT) {
              ::ReleaseMutex(running);
            }
            ::CloseHandle(running);
          }
          result->Success(flutter::EncodableValue(Kept() && Start()));
        } else if (method == "forget") {
          ::CredDeleteW(notifier::kCredential, CRED_TYPE_GENERIC, 0);
          ::RegDeleteTreeW(HKEY_CURRENT_USER, notifier::kStateKey);
          Signal(notifier::kStopEvent);
          result->Success();
        } else if (method == "said") {
          // The newest notification said in the app: not again.
          const auto last = Whole(call.arguments());
          if (last.has_value() && *last >= 0) {
            const uint64_t value = static_cast<uint64_t>(*last);
            ::RegSetKeyValueW(HKEY_CURRENT_USER, notifier::kStateKey,
                              notifier::kLast, REG_QWORD, &value,
                              sizeof(value));
          }
          result->Success();
        } else if (method == "state") {
          flutter::EncodableMap state;
          const auto put = [&state](const char* name,
                                    flutter::EncodableValue value) {
            state[flutter::EncodableValue(name)] = std::move(value);
          };
          put("here", flutter::EncodableValue(
                          ::GetFileAttributesW(Program().c_str()) !=
                          INVALID_FILE_ATTRIBUTES));
          put("kept", flutter::EncodableValue(Kept()));
          put("running",
              flutter::EncodableValue(Running()));
          put("status", flutter::EncodableValue(Status()));
          if (const auto last = Number(notifier::kLast)) {
            put("last", flutter::EncodableValue(*last));
          }
          if (const auto ok = Number(notifier::kLastOk)) {
            put("lastOk", flutter::EncodableValue(*ok));
          }
          result->Success(flutter::EncodableValue(state));
        } else {
          result->NotImplemented();
        }
      });
}
