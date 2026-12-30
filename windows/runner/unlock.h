#ifndef RUNNER_UNLOCK_H_
#define RUNNER_UNLOCK_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>
#include <windows.h>

#include <map>
#include <memory>
#include <mutex>
#include <string>

// Windows Hello (fingerprint, face or PIN) over the "sahub/unlock" channel
// (lib/services/device_unlock.dart): "available" (is it set up here)
// answers "yes" or "no"; "ask" takes {title} and answers "yes", "no" or
// "cannot". The app never sees the fingerprint, face or PIN, only that
// answer.
class UnlockChannel {
 public:
  // Windows answers on another thread. The answer is kept in |answers_| and
  // |window| gets this message, which it passes on to Answered; the message
  // says only which question, so nobody else can answer by sending one.
  static constexpr UINT kAnswered = WM_APP + 2;

  UnlockChannel(flutter::BinaryMessenger* messenger, HWND window);
  ~UnlockChannel();

  void Answered(WPARAM request);

  // Filled on Windows' thread, read on the app's.
  struct Answers {
    std::mutex lock;
    std::map<WPARAM, const char*> said;
  };

 private:
  using Result = flutter::MethodResult<flutter::EncodableValue>;

  // Each starts asking; false when Windows couldn't be asked.
  bool StartAvailable(WPARAM request);
  bool StartAsk(WPARAM request, const std::wstring& title);

  HWND window_;
  WPARAM last_request_ = 0;
  std::shared_ptr<Answers> answers_ = std::make_shared<Answers>();
  std::map<WPARAM, std::unique_ptr<Result>> waiting_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_UNLOCK_H_
