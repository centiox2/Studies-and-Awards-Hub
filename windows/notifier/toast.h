#ifndef NOTIFIER_TOAST_H_
#define NOTIFIER_TOAST_H_

#include <string>
#include <vector>

#include "online.h"

namespace toast {

// Shows them as the app itself does (lib/services/desktop_toast_io.dart):
// the same name, logo and look; a click opens the link, which starts the app
// if it's closed. With one sound for all of them, unless Windows is asked to
// keep quiet.
void Show(const std::vector<online::Toast>& toasts, const std::wstring& sound);

// Takes the app's notifications out of the Action Centre, but for the one
// called [tag]; waits until that one is there.
void KeepOnly(const std::wstring& tag);

}  // namespace toast

#endif  // NOTIFIER_TOAST_H_
