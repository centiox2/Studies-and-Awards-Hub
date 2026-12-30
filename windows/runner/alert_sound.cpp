#include "alert_sound.h"

#include <windows.h>

#include <mmsystem.h>
#include <shellapi.h>

#include <atomic>
#include <mutex>
#include <thread>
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

namespace {

// Almost nothing (one step up and down, which nobody hears), for as long as
// speakers and headsets take to wake up: without it they miss the start of a
// short sound.
std::vector<uint8_t> WakingUp() {
  constexpr uint32_t kRate = 44100;
  constexpr uint32_t kSamples = kRate * 7 / 10;
  constexpr uint32_t kBytes = kSamples * 2;
  std::vector<uint8_t> wav;
  wav.reserve(44 + kBytes);
  const auto text = [&wav](const char* s) { wav.insert(wav.end(), s, s + 4); };
  const auto number = [&wav](uint32_t v, int bytes) {
    for (int i = 0; i < bytes; i++) {
      wav.push_back(static_cast<uint8_t>(v >> (8 * i)));
    }
  };
  text("RIFF");
  number(36 + kBytes, 4);
  text("WAVE");
  text("fmt ");
  number(16, 4);
  number(1, 2);  // PCM
  number(1, 2);  // one channel
  number(kRate, 4);
  number(kRate * 2, 4);
  number(2, 2);
  number(16, 2);
  text("data");
  number(kBytes, 4);
  for (uint32_t i = 0; i < kSamples; i++) {
    number(i % 2 == 0 ? 1u : 0xFFFFu, 2);
  }
  return wav;
}

}  // namespace

bool PlayAlertSound(std::vector<uint8_t> wav) {
  if ((!wav.empty() && wav.size() < 44) || ::waveOutGetNumDevs() == 0) {
    return false;
  }
  static std::atomic<uint32_t> latest{0};
  const uint32_t mine = ++latest;
  // One after the other on a thread of its own: each is played to its end
  // before the next starts.
  std::thread([wav = std::move(wav), mine] {
    static std::mutex& one_at_a_time = *new std::mutex;
    const std::lock_guard<std::mutex> lock(one_at_a_time);
    if (mine != latest) {
      return;
    }
    // (Never freed: the app may close while it plays.)
    static const std::vector<uint8_t>& waking =
        *new std::vector<uint8_t>(WakingUp());
    ::PlaySoundW(reinterpret_cast<LPCWSTR>(waking.data()), nullptr,
                 SND_MEMORY | SND_SYNC | SND_NODEFAULT | SND_SYSTEM);
    if (mine != latest) {
      return;
    }
    if (wav.empty()) {
      ::PlaySoundW(L"Notification.Default", nullptr,
                   SND_ALIAS | SND_SYNC | SND_SYSTEM);
    } else {
      ::PlaySoundW(reinterpret_cast<LPCWSTR>(wav.data()), nullptr,
                   SND_MEMORY | SND_SYNC | SND_NODEFAULT | SND_SYSTEM);
    }
  }).detach();
  return true;
}
