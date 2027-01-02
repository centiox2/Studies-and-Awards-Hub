#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <shellapi.h>

#include <functional>
#include <memory>
#include <string>
#include <utility>

#include "device_facts.h"
#include "notifier_link.h"
#include "spell_check.h"
#include "taskbar_badge.h"
#include "unlock.h"
#include "win32_window.h"

// A window that hosts a Flutter view, with S&A Hub's tray icon: closing the
// window can leave the app running there (so notifications keep coming),
// and it can start with Windows, hidden. Dart drives it over the
// "sahub/desktop" channel (lib/services/desktop_shell.dart).
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |start_hidden|: started with Windows, so the window waits in the tray.
  // |link|: the sahub:// link it was opened with (empty: none).
  FlutterWindow(const flutter::DartProject& project, bool start_hidden,
                std::string link);
  virtual ~FlutterWindow();

  // [done] is called when the app has drawn its first page and its window
  // is open. Before Create.
  void SetOnFirstFrame(std::function<void()> done) {
    on_first_frame_ = std::move(done);
  }

  // Sent by a second copy of the app (opened from a shortcut) to bring
  // this one up instead.
  static UINT ShowRequestMessage();

  // WM_COPYDATA from a second copy: a sahub:// link to open here.
  static constexpr ULONG_PTR kLinkCopyData = 0x5341484C;  // "SAHL"

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetUpChannel();
  void SetUpLinks();
  void SetKeepInTray(bool keep);
  void AddTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayMenu();
  void HideToTray();
  void ShowFromTray();
  void Quit();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::function<void()> on_first_frame_;

  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> links_;
  std::unique_ptr<SpellCheckChannel> spell_;
  std::unique_ptr<UnlockChannel> unlock_;
  std::unique_ptr<NotifierLink> notifier_;
  std::unique_ptr<DeviceFactsChannel> device_;

  // The link it was opened with, until the app asks for it.
  std::string initial_link_;

  bool start_hidden_;
  bool keep_in_tray_ = false;
  bool quitting_ = false;
  bool tray_added_ = false;
  TaskbarBadge badge_;
  NOTIFYICONDATAW tray_ = {};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
