#ifndef RUNNER_TITLE_BAR_H_
#define RUNNER_TITLE_BAR_H_

#include <windows.h>

#include <optional>

// S&A Hub's own title bar, in place of Windows': the logo, the name and the
// three buttons, in the colours of the app's menu so the two are one frame
// round the page.
//
// It is drawn here and not by Flutter: it's there on every page (signing in,
// locked, a window over the page), it answers while the app is busy, and
// Windows still knows what each part is, so dragging, double-clicking,
// resizing from the top edge and Windows 11's snap layouts (over the middle
// button) work as in any other window.
class TitleBar {
 public:
  struct Colors {
    COLORREF bar;
    COLORREF text;
    // The second words, and all of it while another window is in use.
    COLORREF quiet;
    // Behind a button under the pointer, and one held down.
    COLORREF hover;
    COLORREF press;
    bool dark;
  };

  TitleBar();
  ~TitleBar();

  TitleBar(const TitleBar&) = delete;
  TitleBar& operator=(const TitleBar&) = delete;

  // How tall it is, in this window's pixels.
  static int Height(HWND window);

  // Once the window is made: takes Windows' own bar away.
  void Attach(HWND window);

  // The app's colours (light, dark), sent by the app.
  void SetColors(HWND window, const Colors& colors);

  // Answers what is about the bar. Nothing: the window goes on with it.
  std::optional<LRESULT> Handle(HWND window, UINT message, WPARAM wparam,
                                LPARAM lparam);

 private:
  LRESULT Calculate(HWND window, WPARAM wparam, LPARAM lparam);
  LRESULT HitTest(HWND window, LPARAM lparam);
  // Where a button (HTMINBUTTON, HTMAXBUTTON, HTCLOSE) is, in the window.
  RECT ButtonRect(HWND window, LRESULT part) const;
  void Hover(HWND window, LRESULT part);
  void Press(HWND window, LRESULT part);
  void Redraw(HWND window) const;
  void Paint(HWND window);
  void Draw(HWND window, HDC dc, int width, int height) const;
  void ShowMenu(HWND window, POINT at) const;

  Colors colors_;
  bool active_ = true;
  bool own_font_ = false;
  LRESULT hovered_ = HTNOWHERE;
  LRESULT pressed_ = HTNOWHERE;
  ULONG_PTR gdiplus_ = 0;
};

#endif  // RUNNER_TITLE_BAR_H_
