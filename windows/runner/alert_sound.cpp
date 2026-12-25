#include "alert_sound.h"

#include <windows.h>

#include <mmsystem.h>
#include <shellapi.h>

#include <utility>

namespace {

constexpr wchar_t kToastsKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications";
// (The app's name for its notifications: lib/services/desktop_toast_io.dart.)
constexpr wchar_t kAppKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Notifications\\Settings\\"
    L"StudiesAndAwards.SAHub";

// Off only when Windows says so: nothing there means on.
bool SwitchedOff(const wchar_t* key, const wchar_t* name) {
  DWORD value = 1;
  DWORD size = sizeof(value);
  return ::RegGetValueW(HKEY_CURRENT_USER, key, name, RRF_RT_REG_DWORD,
                        nullptr, &value, &size) == ERROR_SUCCESS &&
         value == 0;
}

// Do not disturb (Focus assist): 0 off, 1 priority only, 2 alarms only.
// Windows has no public call that says so; when this one isn't there, or
// fails, it counts as off.
bool DoNotDisturb() {
  struct StateName {
    ULONG data[2];
  };
  using Query = LONG(NTAPI*)(const StateName*, const void*, const void*,
                             ULONG*, void*, ULONG*);
  static const Query query = [] {
    const HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
    return ntdll == nullptr ? nullptr
                            : reinterpret_cast<Query>(::GetProcAddress(
                                  ntdll, "NtQueryWnfStateData"));
  }();
  if (query == nullptr) {
    return false;
  }
  const StateName focus_assist = {{0xA3BF1C75, 0x0D83063E}};
  ULONG stamp = 0;
  DWORD value = 0;
  ULONG size = sizeof(value);
  return query(&focus_assist, nullptr, nullptr, &stamp, &value, &size) >= 0 &&
         size == sizeof(value) && (value == 1 || value == 2);
}

}  // namespace

std::string WhatHoldsNotifications() {
  if (SwitchedOff(kToastsKey, L"ToastEnabled")) {
    return "off";
  }
  if (SwitchedOff(kAppKey, L"Enabled")) {
    return "app_off";
  }
  if (DoNotDisturb()) {
    return "dnd";
  }
  QUERY_USER_NOTIFICATION_STATE state;
  if (SUCCEEDED(::SHQueryUserNotificationState(&state)) &&
      (state == QUNS_BUSY || state == QUNS_RUNNING_D3D_FULL_SCREEN ||
       state == QUNS_PRESENTATION_MODE)) {
    return "busy";
  }
  return "";
}

bool SoundTurnedOffInWindows() {
  // An empty name: "Play a sound when a notification arrives" is off.
  wchar_t sound[MAX_PATH] = {};
  DWORD size = sizeof(sound);
  return ::RegGetValueW(HKEY_CURRENT_USER, kAppKey, L"SoundFile",
                        RRF_RT_REG_SZ, nullptr, sound,
                        &size) == ERROR_SUCCESS &&
         sound[0] == L'\0';
}

bool PlayAlertSound(std::vector<uint8_t> wav) {
  // Windows reads it from here while it plays, so it stays until the next.
  static std::vector<uint8_t> playing;
  if (wav.size() < 44) {
    return false;
  }
  ::PlaySoundW(nullptr, nullptr, 0);
  playing = std::move(wav);
  return ::PlaySoundW(reinterpret_cast<LPCWSTR>(playing.data()), nullptr,
                      SND_MEMORY | SND_ASYNC | SND_NODEFAULT | SND_SYSTEM) ==
         TRUE;
}
