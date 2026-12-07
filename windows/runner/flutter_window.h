#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <shellapi.h>

#include <memory>

#include "win32_window.h"

// A window that hosts a Flutter view, with S&A Hub's tray icon: closing the
// window can leave the app running there (so notifications keep coming),
// and it can start with Windows, hidden. Dart drives it over the
// "sahub/desktop" channel (lib/services/desktop_shell.dart).
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // |start_hidden|: started with Windows, so the window waits in the tray.
  FlutterWindow(const flutter::DartProject& project, bool start_hidden);
  virtual ~FlutterWindow();

  // Sent by a second copy of the app (opened from a shortcut) to bring
  // this one up instead.
  static UINT ShowRequestMessage();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetUpChannel();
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
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  bool start_hidden_;
  bool keep_in_tray_ = false;
  bool quitting_ = false;
  bool tray_added_ = false;
  NOTIFYICONDATAW tray_ = {};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
