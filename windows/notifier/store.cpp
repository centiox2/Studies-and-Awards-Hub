#include "store.h"

#include <windows.h>

#include <wincred.h>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.h>

#include "shared.h"

namespace store {

std::optional<Account> Read() {
  PCREDENTIALW saved = nullptr;
  if (!::CredReadW(notifier::kCredential, CRED_TYPE_GENERIC, 0, &saved)) {
    return std::nullopt;
  }
  const std::string raw(reinterpret_cast<const char*>(saved->CredentialBlob),
                        saved->CredentialBlobSize);
  ::SecureZeroMemory(saved->CredentialBlob, saved->CredentialBlobSize);
  ::CredFree(saved);
  try {
    const auto json =
        winrt::Windows::Data::Json::JsonObject::Parse(winrt::to_hstring(raw));
    Account a;
    a.url = json.GetNamedString(L"url");
    a.apikey = json.GetNamedString(L"apikey");
    a.key = json.GetNamedString(L"key");
    a.sound = json.GetNamedString(L"sound", L"system");
    a.todos = json.GetNamedBoolean(L"todos", true);
    if (a.url.empty() || a.apikey.empty() || a.key.empty()) {
      return std::nullopt;
    }
    return a;
  } catch (const winrt::hresult_error&) {
    return std::nullopt;
  }
}

void Forget() {
  ::CredDeleteW(notifier::kCredential, CRED_TYPE_GENERIC, 0);
}

std::optional<uint64_t> Number(const wchar_t* name) {
  uint64_t value = 0;
  DWORD size = sizeof(value);
  if (::RegGetValueW(HKEY_CURRENT_USER, notifier::kStateKey, name,
                     RRF_RT_REG_QWORD, nullptr, &value,
                     &size) != ERROR_SUCCESS) {
    return std::nullopt;
  }
  return value;
}

std::wstring Text(const wchar_t* name) {
  wchar_t value[128] = {};
  DWORD size = sizeof(value);
  if (::RegGetValueW(HKEY_CURRENT_USER, notifier::kStateKey, name,
                     RRF_RT_REG_SZ, nullptr, value, &size) != ERROR_SUCCESS) {
    return L"";
  }
  return value;
}

void Set(const wchar_t* name, uint64_t value) {
  ::RegSetKeyValueW(HKEY_CURRENT_USER, notifier::kStateKey, name, REG_QWORD,
                    &value, sizeof(value));
}

void Set(const wchar_t* name, const std::wstring& value) {
  ::RegSetKeyValueW(HKEY_CURRENT_USER, notifier::kStateKey, name, REG_SZ,
                    value.c_str(),
                    static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t)));
}

}  // namespace store
