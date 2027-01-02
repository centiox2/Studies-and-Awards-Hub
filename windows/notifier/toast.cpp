#include "toast.h"

#include <windows.h>

#include <shlwapi.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.Notifications.h>

#include <fstream>
#include <iterator>

#include "../runner/alert_sound.h"
#include "shared.h"

namespace toast {

namespace {

using winrt::Windows::Data::Xml::Dom::XmlDocument;
using winrt::Windows::UI::Notifications::ToastNotification;
using winrt::Windows::UI::Notifications::ToastNotificationManager;

// As text or an attribute, without what XML can't hold.
std::wstring Escaped(const std::wstring& text) {
  std::wstring out;
  for (const wchar_t c : text) {
    switch (c) {
      case L'&': out += L"&amp;"; break;
      case L'<': out += L"&lt;"; break;
      case L'>': out += L"&gt;"; break;
      case L'"': out += L"&quot;"; break;
      case L'\'': out += L"&#39;"; break;
      default:
        if (c >= 0x20 || c == L'\n' || c == L'\t') out += c;
    }
  }
  return out;
}

std::wstring Folder() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return L"";
  }
  std::wstring folder(path, length);
  folder.resize(folder.find_last_of(L'\\') + 1);
  return folder + L"data\\flutter_assets\\assets\\";
}

// The company's logo as a file:// address; empty when it isn't there.
std::wstring Logo() {
  const std::wstring file = Folder() + L"branding\\logo-square.png";
  wchar_t url[2084];
  DWORD size = ARRAYSIZE(url);
  if (::GetFileAttributesW(file.c_str()) == INVALID_FILE_ATTRIBUTES ||
      FAILED(::UrlCreateFromPathW(file.c_str(), url, &size, 0))) {
    return L"";
  }
  return url;
}

// Windows shows nothing for a name it doesn't know. The app gives it when it
// first runs; this is for when that was lost.
void EnsureKnown() {
  const std::wstring key =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + notifier::kAppId;
  DWORD size = 0;
  if (::RegGetValueW(HKEY_CURRENT_USER, key.c_str(), L"DisplayName",
                     RRF_RT_REG_SZ, nullptr, nullptr,
                     &size) == ERROR_SUCCESS) {
    return;
  }
  constexpr wchar_t kName[] = L"S&A Hub";
  ::RegSetKeyValueW(HKEY_CURRENT_USER, key.c_str(), L"DisplayName", REG_SZ,
                    kName, sizeof(kName));
}

void Sound(const std::wstring& name) {
  if (name == L"off" || !WhatHoldsNotifications().empty() ||
      SoundTurnedOffInWindows()) {
    return;
  }
  std::vector<uint8_t> wav;
  // (Only letters: the name of a file of the app's, never a path.)
  if (name != L"system" && !name.empty() &&
      name.find_first_not_of(L"abcdefghijklmnopqrstuvwxyz") ==
          std::wstring::npos) {
    std::ifstream file(Folder() + L"sounds\\" + name + L".wav",
                       std::ios::binary);
    wav.assign(std::istreambuf_iterator<char>(file), {});
  }
  PlayAlertSound(std::move(wav));
}

}  // namespace

void Show(const std::vector<online::Toast>& toasts,
          const std::wstring& sound) {
  if (toasts.empty()) {
    return;
  }
  EnsureKnown();
  const std::wstring logo = Logo();
  const auto windows =
      ToastNotificationManager::CreateToastNotifier(notifier::kAppId);
  bool shown = false;
  for (const auto& t : toasts) {
    const std::wstring link = Escaped(t.link);
    std::wstring xml =
        L"<toast launch=\"" + link +
        L"\" activationType=\"protocol\"><visual><binding "
        L"template=\"ToastGeneric\">";
    if (!logo.empty()) {
      xml += L"<image placement=\"appLogoOverride\" src=\"" + Escaped(logo) +
             L"\"/>";
    }
    xml += L"<text>" + Escaped(t.title) + L"</text>";
    if (!t.body.empty()) {
      xml += L"<text>" + Escaped(t.body) + L"</text>";
    }
    xml += L"</binding></visual><actions><action content=\"Open\" "
           L"activationType=\"protocol\" arguments=\"" +
           link + L"\"/></actions><audio silent=\"true\"/></toast>";
    try {
      XmlDocument document;
      document.LoadXml(xml);
      ToastNotification one(document);
      // (The same one again takes its own place.)
      one.Tag(winrt::hstring(t.tag.substr(0, 64)));
      one.Group(L"notifier");
      windows.Show(one);
      shown = true;
    } catch (const winrt::hresult_error&) {
      // Windows refused this one; it waits under the app's bell.
    }
  }
  if (shown) {
    Sound(sound);
  }
}

void KeepOnly(const std::wstring& tag) {
  // Windows takes it in by itself, a little later: not there yet when this
  // program ends, it may never be.
  for (int tries = 0; tries < 30; ++tries) {
    bool there = false;
    try {
      const auto history = ToastNotificationManager::History();
      for (const auto& one : history.GetHistory(notifier::kAppId)) {
        if (one.Tag() == tag) {
          there = true;
          continue;
        }
        try {
          history.Remove(one.Tag(), one.Group(), notifier::kAppId);
        } catch (const winrt::hresult_error&) {
          // (One without a name can't be taken away by itself.)
        }
      }
    } catch (const winrt::hresult_error&) {
      // They stay until dismissed.
      return;
    }
    if (there) {
      return;
    }
    ::Sleep(100);
  }
}

}  // namespace toast
