// S&A Hub's notifier: Windows notifications while the app is closed. See
// docs/windows-agent.md. It has no window; the app
// (windows/runner/notifier_link.cpp) starts it, gives it its key and tells
// it to look again; Windows starts it when the person signs in.
#include <winsock2.h>
#include <ws2ipdef.h>
#include <windows.h>

#include <iphlpapi.h>
#include <powrprof.h>
#include <winrt/base.h>

#include <algorithm>
#include <random>
#include <string>

#include "online.h"
#include "shared.h"
#include "store.h"
#include "toast.h"

namespace {

constexpr DWORD kSecond = 1000;
constexpr DWORD kMinute = 60 * kSecond;

// With the live connection up, it still asks now and then: a to-do made on a
// phone rings nobody.
constexpr DWORD kAskAgain = 10 * kMinute;
// Without it (an office network may not let it through).
constexpr DWORD kAskWithout = 2 * kMinute;
constexpr DWORD kLongestWait = 5 * kMinute;

HANDLE g_woke = nullptr;  // The network changed, or the computer woke up.

ULONGLONG g_started = 0;

DWORD Somewhat(DWORD about) {
  // Every computer in the office hears the same bell: not all at once.
  static std::mt19937 dice{std::random_device{}()};
  return about + std::uniform_int_distribution<DWORD>(0, about / 2)(dice);
}

uint64_t UnixNow() {
  FILETIME t;
  ::GetSystemTimeAsFileTime(&t);
  const uint64_t ticks =
      (static_cast<uint64_t>(t.dwHighDateTime) << 32) | t.dwLowDateTime;
  return ticks / 10000000ULL - 11644473600ULL;
}

bool AppOpen() {
  const HANDLE app =
      ::OpenMutexW(SYNCHRONIZE, FALSE, notifier::kAppMutex);
  if (app == nullptr) {
    return false;
  }
  // (Not kept: the installer takes it for the app.)
  ::CloseHandle(app);
  return true;
}

// The app's process, to know at once when it has closed. Null while it is
// only starting.
HANDLE AppProcess() {
  const HWND window =
      ::FindWindowW(notifier::kAppWindowClass, notifier::kAppWindowTitle);
  DWORD id = 0;
  if (window == nullptr || !::GetWindowThreadProcessId(window, &id)) {
    return nullptr;
  }
  return ::OpenProcess(SYNCHRONIZE, FALSE, id);
}

void Status(const wchar_t* now) {
  if (store::Text(notifier::kStatus) != now) {
    store::Set(notifier::kStatus, std::wstring(now));
  }
}

// Crashed: starts again, unless it only just had.
LONG WINAPI Crashed(EXCEPTION_POINTERS*) {
  if (::GetTickCount64() - g_started > kMinute) {
    wchar_t path[MAX_PATH];
    const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
    if (length > 0 && length < MAX_PATH) {
      wchar_t command[] = L"sahub_notifier.exe --again";
      STARTUPINFOW how = {sizeof(how)};
      PROCESS_INFORMATION made = {};
      if (::CreateProcessW(path, command, nullptr, nullptr, FALSE, 0, nullptr,
                           nullptr, &how, &made)) {
        ::CloseHandle(made.hThread);
        ::CloseHandle(made.hProcess);
      }
    }
  }
  return EXCEPTION_EXECUTE_HANDLER;
}

ULONG CALLBACK PowerChanged(PVOID, ULONG type, PVOID) {
  if (type == PBT_APMRESUMEAUTOMATIC) {
    ::SetEvent(g_woke);
  }
  return ERROR_SUCCESS;
}

void WINAPI NetworkChanged(PVOID, PMIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE) {
  ::SetEvent(g_woke);
}

// Ends the one that's running, and waits until it has.
void StopRunning() {
  const HANDLE stop =
      ::OpenEventW(EVENT_MODIFY_STATE, FALSE, notifier::kStopEvent);
  if (stop != nullptr) {
    ::SetEvent(stop);
    ::CloseHandle(stop);
  }
  const HANDLE running = ::OpenMutexW(SYNCHRONIZE, FALSE, notifier::kMutex);
  if (running != nullptr) {
    ::WaitForSingleObject(running, 10 * kSecond);
    ::CloseHandle(running);
  }
}

class Notifier {
 public:
  Notifier(HANDLE stop, HANDLE look) : stop_(stop), look_(look) {}

  void Run() {
    for (;;) {
      if (AppOpen()) {
        if (!WhileAppOpen()) {
          return;
        }
        continue;
      }
      const auto account = store::Read();
      if (!account) {
        // Nothing to do until the app starts it again.
        Status(L"off");
        return;
      }
      if (!WhileAppClosed(*account)) {
        return;
      }
    }
  }

 private:
  // The app says what is new itself. False: it's time to end.
  bool WhileAppOpen() {
    bell_.Close();
    Status(L"app");
    ::SetProcessWorkingSetSize(::GetCurrentProcess(), static_cast<SIZE_T>(-1),
                               static_cast<SIZE_T>(-1));
    while (AppOpen()) {
      const HANDLE app = AppProcess();
      const HANDLE waits[] = {stop_, app};
      const DWORD result =
          ::WaitForMultipleObjects(app == nullptr ? 1 : 2, waits, FALSE,
                                   app == nullptr ? 2 * kSecond : INFINITE);
      if (app != nullptr) {
        ::CloseHandle(app);
      }
      if (result == WAIT_OBJECT_0) {
        return false;
      }
      // Updating closes the app and opens it again.
      if (::WaitForSingleObject(stop_, 3 * kSecond) == WAIT_OBJECT_0) {
        return false;
      }
    }
    // To-dos due while the app was open were said by it.
    store::Set(notifier::kTodosAt, std::wstring());
    return true;
  }

  // False: it's time to end. True: the app opened, or the account changed.
  bool WhileAppClosed(const store::Account& account) {
    DWORD failed = 0;      // in a row, asking
    DWORD lost = 0;        // in a row, connecting
    ULONGLONG ask_at = 0;  // now
    ULONGLONG connect_at = 0;
    ULONGLONG beat_at = 0;
    // (Since when its last look was: also to-dos due while it was off.)
    std::wstring todos_at = store::Text(notifier::kTodosAt);
    for (;;) {
      ULONGLONG now = ::GetTickCount64();
      if (!bell_.open() && now >= connect_at) {
        bell_.Open(account);
        connect_at = now + Backoff(++lost);
        beat_at = now + online::Bell::kBeat;
      }
      if (now >= beat_at && bell_.open()) {
        if (!bell_.Beat()) {
          bell_.Close();
          connect_at = now;
        }
        beat_at = now + online::Bell::kBeat;
      }
      if (now >= ask_at) {
        const auto news =
            online::Ask(account, store::Number(notifier::kLast), todos_at);
        now = ::GetTickCount64();
        if (news && !news->ok) {
          SignedOut(account);
          return false;
        }
        // The app opened while it asked: it says it. (It hasn't been noted
        // as said, so nothing is lost.)
        if (AppOpen()) {
          return true;
        }
        if (news) {
          failed = 0;
          // First noted, then shown: better one missed by a crash in between
          // than the same ones each time it starts. (It is under the bell.)
          store::Set(notifier::kLast, news->latest);
          todos_at = news->todos_at;
          store::Set(notifier::kTodosAt, todos_at);
          store::Set(notifier::kLastOk, UnixNow());
          Status(bell_.up() ? L"live" : L"waiting");
          toast::Show(news->show, account.sound);
          DWORD next = bell_.up() ? kAskAgain : kAskWithout;
          if (news->next_todo) {
            next = std::min<DWORD>(next, (*news->next_todo + 1) * kSecond);
          }
          ask_at = now + next;
          ::SetProcessWorkingSetSize(::GetCurrentProcess(),
                                     static_cast<SIZE_T>(-1),
                                     static_cast<SIZE_T>(-1));
        } else {
          Status(L"offline");
          ask_at = now + Backoff(++failed);
        }
      }

      ULONGLONG until = ask_at;
      until = std::min(until, bell_.open() ? beat_at : connect_at);
      now = ::GetTickCount64();
      const DWORD wait =
          until > now ? static_cast<DWORD>(until - now) : 0;
      const HANDLE waits[] = {stop_, look_, bell_.rang(), bell_.changed(),
                              g_woke};
      switch (::WaitForMultipleObjects(ARRAYSIZE(waits), waits, FALSE, wait)) {
        case WAIT_OBJECT_0:
          return false;
        case WAIT_OBJECT_0 + 1:
          // The app opened or changed something: everything afresh.
          return true;
        case WAIT_OBJECT_0 + 2:
          // (After a little: several often come together.)
          ask_at = std::min<ULONGLONG>(ask_at,
                                       ::GetTickCount64() + Somewhat(600));
          break;
        case WAIT_OBJECT_0 + 3:
          if (bell_.up()) {
            // Connected: what came just before it was.
            lost = 0;
            ask_at = std::min<ULONGLONG>(ask_at,
                                         ::GetTickCount64() + Somewhat(200));
          } else {
            Status(L"waiting");
          }
          break;
        case WAIT_OBJECT_0 + 4:
          // Awake, or on another network: the old connection is likely dead.
          // (Windows says so several times over.)
          if (::WaitForSingleObject(stop_, 3 * kSecond) == WAIT_OBJECT_0) {
            return false;
          }
          ::ResetEvent(g_woke);
          bell_.Close();
          lost = failed = 0;
          connect_at = ask_at = ::GetTickCount64() + Somewhat(kSecond);
          break;
        default:
          break;
      }
      if (AppOpen()) {
        return true;
      }
    }
  }

  // 4 s, 8 s… up to five minutes, never the same on every computer.
  static DWORD Backoff(DWORD times) {
    const DWORD about =
        std::min<DWORD>(kLongestWait, 2 * kSecond << std::min<DWORD>(times, 8));
    return Somewhat(about);
  }

  // The sign-in ran out, or was ended from somewhere else: says so once (or
  // they'd trust that no news is good news) and forgets the key.
  void SignedOut(const store::Account& account) {
    bell_.Close();
    // (Unless the app has just written a new one.)
    const auto current = store::Read();
    if (current && current->key != account.key) {
      return;
    }
    store::Forget();
    Status(L"signed_out");
    toast::Show({{L"signed-out", L"Notifications have stopped",
                  L"Open S&A Hub and sign in to get them again.",
                  L"sahub://page/start"}},
                L"off");
    toast::KeepOnly(L"signed-out");
  }

  HANDLE stop_;
  HANDLE look_;
  online::Bell bell_;
};

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE,
                      _In_ wchar_t* command_line, _In_ int) {
  const std::wstring asked(command_line);
  // The installer, before it replaces this file.
  if (asked.find(L"--stop") != std::wstring::npos) {
    StopRunning();
    return 0;
  }
  // Uninstalling: nothing of it stays behind.
  if (asked.find(L"--remove") != std::wstring::npos) {
    StopRunning();
    store::Forget();
    ::RegDeleteTreeW(HKEY_CURRENT_USER, notifier::kStateKey);
    return 0;
  }

  const HANDLE single = ::CreateMutexW(nullptr, TRUE, notifier::kMutex);
  if (single == nullptr) {
    return 1;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    // One at a time. One that's just ending is waited for; one that runs is
    // told to look again.
    const HANDLE look =
        ::OpenEventW(EVENT_MODIFY_STATE, FALSE, notifier::kLookEvent);
    if (look != nullptr) {
      ::SetEvent(look);
      ::CloseHandle(look);
    }
    const DWORD gone = ::WaitForSingleObject(single, 5 * kSecond);
    if (gone != WAIT_OBJECT_0 && gone != WAIT_ABANDONED) {
      ::CloseHandle(single);
      return 0;
    }
  }
  g_started = ::GetTickCount64();
  ::SetUnhandledExceptionFilter(Crashed);
  g_woke = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  const HANDLE stop =
      ::CreateEventW(nullptr, TRUE, FALSE, notifier::kStopEvent);
  const HANDLE look =
      ::CreateEventW(nullptr, FALSE, FALSE, notifier::kLookEvent);
  ::ResetEvent(stop);

  DEVICE_NOTIFY_SUBSCRIBE_PARAMETERS power = {PowerChanged, nullptr};
  HPOWERNOTIFY power_handle = nullptr;
  ::PowerRegisterSuspendResumeNotification(DEVICE_NOTIFY_CALLBACK, &power,
                                           &power_handle);
  HANDLE network = nullptr;
  ::NotifyIpInterfaceChange(AF_UNSPEC, NetworkChanged, nullptr, FALSE,
                            &network);

  try {
    winrt::init_apartment();
    Notifier(stop, look).Run();
  } catch (...) {
    // Something Windows wouldn't do. Started again with the app, or when
    // the person next signs in to Windows.
    Status(L"stopped");
  }

  if (network != nullptr) {
    ::CancelMibChangeNotify2(network);
  }
  if (power_handle != nullptr) {
    ::PowerUnregisterSuspendResumeNotification(power_handle);
  }
  ::ReleaseMutex(single);
  ::CloseHandle(single);
  return 0;
}
