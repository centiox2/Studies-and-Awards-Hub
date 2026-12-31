#ifndef RUNNER_TASKBAR_BADGE_H_
#define RUNNER_TASKBAR_BADGE_H_

#include <windows.h>

// The number of new things on S&A Hub's button in the taskbar: a small
// round mark on its corner, as other apps have.
class TaskbarBadge {
 public:
  // Sent to a window once its button is in the taskbar (each time it's
  // shown again, and when Explorer restarts): the mark is put on again.
  static UINT ButtonCreatedMessage();

  // [count] 0 takes it off.
  void Set(HWND window, int count, COLORREF color);

  void PutAgain(HWND window);

 private:
  int count_ = 0;
  COLORREF color_ = RGB(0xC6, 0x28, 0x28);
};

#endif  // RUNNER_TASKBAR_BADGE_H_
