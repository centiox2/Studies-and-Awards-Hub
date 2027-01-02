#ifndef NOTIFIER_SHARED_H_
#define NOTIFIER_SHARED_H_

// What the app (windows/runner/notifier_link.cpp) and the notifier
// (windows/notifier) both have to call by the same name. See
// docs/windows-agent.md.

namespace notifier {

// Beside client_tracker.exe.
constexpr wchar_t kProgram[] = L"sahub_notifier.exe";

// The app's own (windows/runner/main.cpp): held while it is open.
constexpr wchar_t kAppMutex[] = L"Local\\StudiesAndAwards.SAHub";
constexpr wchar_t kAppWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kAppWindowTitle[] = L"S&A Hub - Studies and Awards Limited";

// Held while the notifier runs (one for each Windows session).
constexpr wchar_t kMutex[] = L"Local\\StudiesAndAwards.SAHub.Notifier";
// Ends it, and has it look again (the app opened, or changed something).
constexpr wchar_t kStopEvent[] = L"Local\\StudiesAndAwards.SAHub.Notifier.Stop";
constexpr wchar_t kLookEvent[] = L"Local\\StudiesAndAwards.SAHub.Notifier.Look";

// Windows Credential Manager: JSON with the online database's address and
// public key, this computer's own key, the sound, and whether to-dos remind.
// Written by the app.
constexpr wchar_t kCredential[] = L"StudiesAndAwards.SAHub.Notifier";

// HKEY_CURRENT_USER: where it has got to, and how it is. Nothing private.
constexpr wchar_t kStateKey[] = L"Software\\StudiesAndAwards\\SAHub\\Notifier";
constexpr wchar_t kLast[] = L"Last";          // QWORD: newest notification
constexpr wchar_t kTodosAt[] = L"TodosAt";    // text: to-dos said until then
constexpr wchar_t kStatus[] = L"Status";      // text: see docs
constexpr wchar_t kLastOk[] = L"LastOk";      // QWORD: seconds since 1970

// How Windows knows the app's notifications
// (lib/services/desktop_toast_io.dart).
constexpr wchar_t kAppId[] = L"StudiesAndAwards.SAHub";

}  // namespace notifier

#endif  // NOTIFIER_SHARED_H_
