#ifndef RUNNER_SPLASH_H_
#define RUNNER_SPLASH_H_

#include <windows.h>

#include <atomic>
#include <thread>

// The small window that shows while S&A Hub starts: the logo, the version
// and a moving line, until the app has drawn its first page. It has a
// thread of its own, so the line moves while the app is busy starting, and
// everything it used is freed when it closes.
class Splash {
 public:
  Splash() = default;
  ~Splash();

  Splash(const Splash&) = delete;
  Splash& operator=(const Splash&) = delete;

  // Opens it (once). The app starts the same without it when it can't.
  void Show();

  // Fades it out. Returns at once; does nothing when it isn't open.
  void Close() { closing_ = true; }

 private:
  std::thread thread_;
  std::atomic<bool> closing_{false};
};

#endif  // RUNNER_SPLASH_H_
