#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>
#include <vector>

#include "alert_sound.h"
#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

// The tray icon's messages to this window.
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayId = 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;

// Windows › Settings › Apps › Startup lists it by this name.
constexpr wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunValue[] = L"S&A Hub";

// Starts with Windows: this program, hidden in the tray; or only the small
// one that shows notifications (|notifier|).
void SetStartWithWindows(bool on, bool notifier) {
  if (!on) {
    ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunValue);
    return;
  }
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return;
  }
  std::wstring program(path, length);
  if (notifier) {
    program = NotifierLink::Program();
  }
  const std::wstring command =
      L"\"" + program + (notifier ? L"\"" : L"\" --background");
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunValue, REG_SZ,
                    command.c_str(),
                    static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
}

// Whether this program runs from the folder S&A Hub's installer put it in
// for this person (the AppId in installer/client_tracker.iss).
bool IsInstalledCopy() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return false;
  }
  wchar_t folder[MAX_PATH] = {};
  DWORD size = sizeof(folder);
  if (::RegGetValueW(HKEY_CURRENT_USER,
                     L"Software\\Microsoft\\Windows\\CurrentVersion\\"
                     L"Uninstall\\{5B7E2C64-8F3A-4C2D-9E1B-6A4D0C3F7A21}_is1",
                     L"InstallLocation", RRF_RT_REG_SZ, nullptr, folder,
                     &size) != ERROR_SUCCESS) {
    return false;
  }
  std::wstring installed(folder);
  while (!installed.empty() && installed.back() == L'\\') {
    installed.pop_back();
  }
  std::wstring here(path, length);
  here.resize(here.find_last_of(L'\\'));
  return !installed.empty() && ::_wcsicmp(installed.c_str(), here.c_str()) == 0;
}

// A colour the app sent, 0xRRGGBB.
std::optional<COLORREF> ColorArgument(const flutter::EncodableValue* arguments,
                                      const char* name) {
  const auto* map = std::get_if<flutter::EncodableMap>(arguments);
  if (map == nullptr) {
    return std::nullopt;
  }
  const auto found = map->find(flutter::EncodableValue(name));
  if (found == map->end()) {
    return std::nullopt;
  }
  const auto* value = std::get_if<int32_t>(&found->second);
  if (value == nullptr) {
    return std::nullopt;
  }
  return RGB((*value >> 16) & 0xff, (*value >> 8) & 0xff, *value & 0xff);
}

std::optional<bool> BoolArgument(const flutter::EncodableValue* arguments,
                                 const char* name) {
  const auto* map = std::get_if<flutter::EncodableMap>(arguments);
  if (map == nullptr) {
    return std::nullopt;
  }
  const auto found = map->find(flutter::EncodableValue(name));
  if (found == map->end()) {
    return std::nullopt;
  }
  const auto* value = std::get_if<bool>(&found->second);
  if (value == nullptr) {
    return std::nullopt;
  }
  return *value;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden, std::string link)
    : project_(project),
      initial_link_(std::move(link)),
      start_hidden_(start_hidden) {}

FlutterWindow::~FlutterWindow() {}

UINT FlutterWindow::ShowRequestMessage() {
  static const UINT message =
      ::RegisterWindowMessageW(L"StudiesAndAwards.SAHub.Show");
  return message;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetUpChannel();
  SetUpLinks();
  spell_ = std::make_unique<SpellCheckChannel>(
      flutter_controller_->engine()->messenger());
  notifier_ = std::make_unique<NotifierLink>(
      flutter_controller_->engine()->messenger());
  device_ = std::make_unique<DeviceFactsChannel>(
      flutter_controller_->engine()->messenger());
  unlock_ = std::make_unique<UnlockChannel>(
      flutter_controller_->engine()->messenger(), GetHandle());
  // Started with Windows: the tray icon at once, so the window can always
  // be opened (the app's settings follow once it has started).
  if (start_hidden_) {
    keep_in_tray_ = true;
    AddTrayIcon();
  }
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Started with Windows: the window stays hidden until it's opened from
  // the tray.
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
    if (on_first_frame_) {
      on_first_frame_();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetUpChannel() {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "sahub/desktop",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "configure") {
          const auto keep = BoolArgument(call.arguments(), "keepInTray");
          // Opened with Windows by an older version, to wait in the tray:
          // the notifier does that now.
          if (keep == false && start_hidden_ &&
              BoolArgument(call.arguments(), "startNotifier") == true) {
            SetStartWithWindows(
                BoolArgument(call.arguments(), "startWithWindows")
                    .value_or(false),
                true);
            Quit();
            result->Success();
            return;
          }
          if (keep.has_value()) {
            SetKeepInTray(*keep);
          }
          const auto startup =
              BoolArgument(call.arguments(), "startWithWindows");
          if (startup.has_value()) {
            SetStartWithWindows(
                *startup, BoolArgument(call.arguments(), "startNotifier")
                              .value_or(false));
          }
          result->Success();
        } else if (method == "titleBar") {
          const auto* a = call.arguments();
          const auto bar = ColorArgument(a, "bar");
          const auto text = ColorArgument(a, "text");
          const auto quiet = ColorArgument(a, "quiet");
          const auto hover = ColorArgument(a, "hover");
          const auto press = ColorArgument(a, "press");
          const auto dark = BoolArgument(a, "dark");
          if (bar && text && quiet && hover && press && dark &&
              GetHandle() != nullptr) {
            title_bar_.SetColors(
                GetHandle(),
                {*bar, *text, *quiet, *hover, *press, *dark});
          }
          result->Success();
        } else if (method == "badge") {
          // How much is new, on the button in the taskbar.
          const auto color = ColorArgument(call.arguments(), "color");
          const auto* map =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (map != nullptr && color.has_value()) {
            const auto found = map->find(flutter::EncodableValue("count"));
            const auto* count = found == map->end()
                                    ? nullptr
                                    : std::get_if<int32_t>(&found->second);
            if (count != nullptr) {
              badge_.Set(GetHandle(), *count, *color);
            }
          }
          result->Success();
        } else if (method == "show") {
          ShowFromTray();
          result->Success();
        } else if (method == "isInstalledCopy") {
          result->Success(flutter::EncodableValue(IsInstalledCopy()));
        } else if (method == "quit") {
          // Restarting to update (lib/services/update_check.dart).
          Quit();
          result->Success();
        } else if (method == "trimMemory") {
          // In the tray or minimised: hands memory the app isn't touching
          // back to Windows (it comes back as needed). Never while it's
          // showing.
          if (GetHandle() != nullptr && (!::IsWindowVisible(GetHandle()) ||
                                         ::IsIconic(GetHandle()))) {
            ::SetProcessWorkingSetSize(::GetCurrentProcess(),
                                       static_cast<SIZE_T>(-1),
                                       static_cast<SIZE_T>(-1));
          }
          result->Success();
        } else if (method == "playSound") {
          // A notification's sound; not over Do not disturb or a
          // presentation ("anyway": Preview, asked for by the person).
          const auto anyway = BoolArgument(call.arguments(), "anyway");
          const auto* map =
              std::get_if<flutter::EncodableMap>(call.arguments());
          const std::vector<uint8_t>* wav = nullptr;
          if (map != nullptr) {
            const auto found = map->find(flutter::EncodableValue("wav"));
            if (found != map->end()) {
              wav = std::get_if<std::vector<uint8_t>>(&found->second);
            }
          }
          const bool allowed =
              anyway.value_or(false) ||
              (WhatHoldsNotifications().empty() && !SoundTurnedOffInWindows());
          result->Success(flutter::EncodableValue(
              wav != nullptr && allowed && PlayAlertSound(*wav)));
        } else if (method == "whatHoldsNotifications") {
          result->Success(flutter::EncodableValue(WhatHoldsNotifications()));
        } else if (method == "openNotificationSettings") {
          ::ShellExecuteW(nullptr, L"open", L"ms-settings:notifications",
                          nullptr, nullptr, SW_SHOWNORMAL);
          result->Success();
        } else if (method == "hide") {
          // Closing, with something still on its way online.
          ::ShowWindow(GetHandle(), SW_HIDE);
          result->Success();
        } else if (method == "isHidden") {
          result->Success(flutter::EncodableValue(
              GetHandle() != nullptr && !::IsWindowVisible(GetHandle())));
        } else {
          result->NotImplemented();
        }
      });
}

// sahub:// links (lib/services/app_links.dart): the one it was opened
// with, and those a second copy hands over (WM_COPYDATA).
void FlutterWindow::SetUpLinks() {
  links_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "sahub/links",
      &flutter::StandardMethodCodec::GetInstance());
  links_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "initialLink") {
          if (initial_link_.empty()) {
            result->Success();
          } else {
            result->Success(flutter::EncodableValue(initial_link_));
            initial_link_.clear();
          }
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::SetKeepInTray(bool keep) {
  keep_in_tray_ = keep;
  if (keep) {
    AddTrayIcon();
  } else {
    RemoveTrayIcon();
    // Nothing to open it from any more: bring it back.
    if (GetHandle() != nullptr && !::IsWindowVisible(GetHandle())) {
      ShowFromTray();
    }
  }
}

void FlutterWindow::AddTrayIcon() {
  HWND window = GetHandle();
  if (tray_added_ || window == nullptr) {
    return;
  }
  tray_ = {};
  tray_.cbSize = sizeof(tray_);
  tray_.hWnd = window;
  tray_.uID = kTrayId;
  tray_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_.uCallbackMessage = kTrayMessage;
  tray_.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), 0));
  wcscpy_s(tray_.szTip, L"S&A Hub");
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &tray_) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_);
    tray_added_ = false;
  }
  if (tray_.hIcon != nullptr) {
    ::DestroyIcon(tray_.hIcon);
    tray_.hIcon = nullptr;
  }
}

void FlutterWindow::ShowTrayMenu() {
  HWND window = GetHandle();
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kMenuOpen, L"Open S&&A Hub");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuQuit, L"Quit");
  ::SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  POINT cursor;
  ::GetCursorPos(&cursor);
  // So the menu closes when clicking elsewhere.
  ::SetForegroundWindow(window);
  const UINT chosen = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x, cursor.y,
      0, window, nullptr);
  ::PostMessageW(window, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (chosen == kMenuOpen) {
    ShowFromTray();
  } else if (chosen == kMenuQuit) {
    Quit();
  }
}

void FlutterWindow::HideToTray() {
  ::ShowWindow(GetHandle(), SW_HIDE);
  if (channel_) {
    channel_->InvokeMethod("hiddenToTray", nullptr);
  }
}

void FlutterWindow::ShowFromTray() {
  HWND window = GetHandle();
  if (window == nullptr) {
    return;
  }
  start_hidden_ = false;
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}

void FlutterWindow::Quit() {
  quitting_ = true;
  ::PostMessageW(GetHandle(), WM_CLOSE, 0, 0);
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (flutter_controller_) {
    channel_ = nullptr;
    links_ = nullptr;
    spell_ = nullptr;
    unlock_ = nullptr;
    notifier_ = nullptr;
    device_ = nullptr;
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // The tray comes first: closing the window must not reach Flutter (which
  // would end the app) while it's kept running there.
  static const UINT taskbar_created =
      ::RegisterWindowMessageW(L"TaskbarCreated");
  if (message == ShowRequestMessage()) {
    ShowFromTray();
    return 0;
  }
  if (message == TaskbarBadge::ButtonCreatedMessage()) {
    badge_.PutAgain(hwnd);
    return 0;
  }
  if (message == taskbar_created && (tray_added_ || keep_in_tray_)) {
    // Explorer restarted, or wasn't there yet when the app started with
    // Windows: the icon has to be added (again).
    RemoveTrayIcon();
    AddTrayIcon();
    return 0;
  }
  switch (message) {
    case WM_COPYDATA: {
      const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (data != nullptr && data->dwData == kLinkCopyData &&
          data->cbData > 0 && data->cbData <= 500 && links_) {
        const std::string link(static_cast<const char*>(data->lpData),
                               data->cbData);
        if (link.rfind("sahub://", 0) == 0) {
          ShowFromTray();
          links_->InvokeMethod("link",
                               std::make_unique<flutter::EncodableValue>(link));
          return TRUE;
        }
      }
      break;
    }
    case UnlockChannel::kAnswered:
      if (unlock_) {
        unlock_->Answered(wparam);
      }
      return 0;
    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
        case WM_LBUTTONDBLCLK:
          ShowFromTray();
          break;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          break;
      }
      return 0;
    case WM_CLOSE:
      if (keep_in_tray_ && tray_added_ && !quitting_) {
        HideToTray();
        return 0;
      }
      break;
    case WM_QUERYENDSESSION:
      // Signing out of Windows, or the installer replacing the app: really
      // close.
      quitting_ = true;
      break;
    case WM_ENDSESSION:
      if (wparam == FALSE) {
        quitting_ = false;
      } else if (keep_in_tray_) {
        ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      }
      break;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
