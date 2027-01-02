#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "read_ahead.h"
#include "splash.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  // Drawn by Skia, not by Impeller (the default since it came to Windows).
  // Impeller keeps the whole window four times over, twice, while it draws:
  // some 200 MB on a 3000x2000 screen, taken from the computer's own memory
  // on laptops. Skia also keeps to the cap the app gives it
  // (lib/services/memory_saver.dart). Weigh both before changing this:
  // perf.yml, 'weight'.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  // Started with Windows: wait in the tray, without opening the window.
  const bool background =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--background") != command_line_arguments.end();

  // Opened from a sahub:// link (Windows starts it with the link).
  std::string link;
  for (const auto& argument : command_line_arguments) {
    if (argument.rfind("sahub://", 0) == 0 && argument.size() <= 500) {
      link = argument;
    }
  }

  // One copy at a time: opening S&A Hub again (it may be in the tray) brings
  // up the one that's running, and hands it the link.
  constexpr wchar_t kTitle[] = L"S&A Hub - Studies and Awards Limited";
  HANDLE single =
      ::CreateMutexW(nullptr, TRUE, L"Local\\StudiesAndAwards.SAHub");
  if (single != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND running = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", kTitle);
    // No window: the other copy is only starting (Windows signing in opens
    // it too), or just closing. Wait for its window, or for it to be gone;
    // two at once would get in each other's way.
    for (int i = 0; running == nullptr && i < 150; ++i) {
      const DWORD gone = ::WaitForSingleObject(single, 100);
      if (gone == WAIT_OBJECT_0 || gone == WAIT_ABANDONED) {
        break;  // This is the one copy now.
      }
      running = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", kTitle);
    }
    if (running != nullptr) {
      if (!background) {
        DWORD process = 0;
        ::GetWindowThreadProcessId(running, &process);
        ::AllowSetForegroundWindow(process);
        ::PostMessageW(running, FlutterWindow::ShowRequestMessage(), 0, 0);
      }
      if (!link.empty()) {
        COPYDATASTRUCT data = {};
        data.dwData = FlutterWindow::kLinkCopyData;
        data.cbData = static_cast<DWORD>(link.size());
        data.lpData = link.data();
        DWORD_PTR ignored = 0;
        ::SendMessageTimeoutW(running, WM_COPYDATA, 0,
                              reinterpret_cast<LPARAM>(&data),
                              SMTO_ABORTIFHUNG, 3000, &ignored);
      }
      ::CloseHandle(single);
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Something to look at while it starts; in the tray there's nothing to
  // wait for.
  Splash splash;
  if (!background) {
    splash.Show();
    ReadAppAhead();
  }

  FlutterWindow window(project, background, link);
  window.SetOnFirstFrame([&splash]() { splash.Close(); });
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kTitle, origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single != nullptr) {
    ::CloseHandle(single);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
