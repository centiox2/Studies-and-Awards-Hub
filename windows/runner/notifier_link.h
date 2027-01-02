#ifndef RUNNER_NOTIFIER_LINK_H_
#define RUNNER_NOTIFIER_LINK_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

// The app's side of the notifier (windows/notifier, docs/windows-agent.md):
// gives it its key, tells it what was said here, starts it and asks how it
// is. Dart drives it over "sahub/notifier"
// (lib/services/windows_notifier.dart).
class NotifierLink {
 public:
  explicit NotifierLink(flutter::BinaryMessenger* messenger);

  // Its file, beside this program.
  static std::wstring Program();

 private:
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_NOTIFIER_LINK_H_
