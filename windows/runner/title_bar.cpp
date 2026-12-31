#include "title_bar.h"

#include <dwmapi.h>
#include <objidl.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <memory>
#include <string>

#include "resource.h"

// GDI+ expects min and max, which this project keeps out of windows.h.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#pragma warning(push)
#pragma warning(disable : 4458)
#include <gdiplus.h>
#pragma warning(pop)

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
// Windows 11 (an older SDK doesn't name them).
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

namespace {

// In pixels of an ordinary screen (96 to the inch).
constexpr int kBar = 36;
constexpr int kButton = 46;
constexpr int kResizeEdge = 5;

constexpr wchar_t kName[] = L"S&A Hub";
constexpr wchar_t kCompany[] = L"Studies and Awards Limited";

// The logo's red for closing is Windows' own, which everyone knows.
constexpr COLORREF kClose = RGB(196, 43, 28);
constexpr COLORREF kClosePressed = RGB(177, 46, 34);

// Until the app has said its own (Clarity.chrome and the rest,
// lib/design/clarity.dart).
constexpr TitleBar::Colors kLight = {
    RGB(244, 243, 241), RGB(28, 28, 26),    RGB(104, 103, 102),
    RGB(231, 230, 228), RGB(218, 217, 214), false};
constexpr TitleBar::Colors kDark = {
    RGB(13, 12, 11), RGB(237, 236, 234), RGB(156, 155, 153),
    RGB(43, 42, 40), RGB(58, 57, 55),    true};

int Px(HWND window, int size) {
  return ::MulDiv(size, ::GetDpiForWindow(window), 96);
}

// How far a maximised window reaches past its screen on each side.
int Overhang(HWND window) {
  const UINT dpi = ::GetDpiForWindow(window);
  return ::GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) +
         ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

bool WindowsIsDark() {
  DWORD light = 1;
  DWORD size = sizeof(light);
  ::RegGetValueW(
      HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
      L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size);
  return light == 0;
}

bool HighContrast() {
  HIGHCONTRASTW contrast = {};
  contrast.cbSize = sizeof(contrast);
  return ::SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(contrast),
                                 &contrast, 0) &&
         (contrast.dwFlags & HCF_HIGHCONTRASTON) != 0;
}

// The app's own letters, beside the program. Only for this program.
std::wstring FontFile() {
  wchar_t path[MAX_PATH];
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length == 0 || length == MAX_PATH) {
    return L"";
  }
  std::wstring folder(path, length);
  folder.resize(folder.find_last_of(L'\\') + 1);
  return folder + L"data\\flutter_assets\\assets\\fonts\\Geist-500.ttf";
}

bool IsButton(LRESULT part) {
  return part == HTMINBUTTON || part == HTMAXBUTTON || part == HTCLOSE;
}

Gdiplus::Color Solid(COLORREF c) {
  return Gdiplus::Color(255, GetRValue(c), GetGValue(c), GetBValue(c));
}

}  // namespace

TitleBar::TitleBar() : colors_(WindowsIsDark() ? kDark : kLight) {
  Gdiplus::GdiplusStartupInput input;
  if (Gdiplus::GdiplusStartup(&gdiplus_, &input, nullptr) != Gdiplus::Ok) {
    gdiplus_ = 0;
  }
  const std::wstring font = FontFile();
  own_font_ = !font.empty() &&
              ::AddFontResourceExW(font.c_str(), FR_PRIVATE, nullptr) > 0;
}

TitleBar::~TitleBar() {
  if (own_font_) {
    ::RemoveFontResourceExW(FontFile().c_str(), FR_PRIVATE, nullptr);
  }
  if (gdiplus_ != 0) {
    Gdiplus::GdiplusShutdown(gdiplus_);
  }
}

int TitleBar::Height(HWND window) { return Px(window, kBar); }

void TitleBar::Attach(HWND window) {
  // Rounded corners, as Windows gives its own windows; it squares them by
  // itself while the window fills the screen or is snapped to a side.
  // (Windows 10 has none and says so: nothing to do.)
  const DWORD round = 2;  // DWMWCP_ROUND
  ::DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE, &round,
                          sizeof(round));
  // Asks for the window's edges again (WM_NCCALCSIZE), now answered here.
  ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE);
}

void TitleBar::SetColors(HWND window, const Colors& colors) {
  colors_ = colors;
  // The window's thin edge and its menu go with them.
  const BOOL dark = colors.dark;
  ::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark,
                          sizeof(dark));
  Redraw(window);
}

std::optional<LRESULT> TitleBar::Handle(HWND window, UINT message,
                                        WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      return Calculate(window, wparam, lparam);

    case WM_NCHITTEST:
      return HitTest(window, lparam);

    case WM_ERASEBKGND:
      return 1;

    case WM_PAINT:
      Paint(window);
      return 0;

    case WM_SIZE:
    case WM_SETTINGCHANGE:
    case WM_THEMECHANGED:
      Redraw(window);
      return std::nullopt;

    case WM_NCACTIVATE:
      active_ = wparam != FALSE;
      Redraw(window);
      // -1: Windows doesn't draw a bar of its own over it.
      return ::DefWindowProcW(window, message, wparam, -1);

    case WM_NCMOUSEMOVE:
      if (pressed_ != HTNOWHERE && ::GetKeyState(VK_LBUTTON) >= 0) {
        Press(window, HTNOWHERE);  // Let go somewhere else.
      }
      Hover(window, static_cast<LRESULT>(wparam));
      if (IsButton(static_cast<LRESULT>(wparam))) {
        return 0;
      }
      return std::nullopt;

    case WM_NCMOUSELEAVE:
      Hover(window, HTNOWHERE);
      Press(window, HTNOWHERE);
      return std::nullopt;

    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
      // Windows would draw its old buttons here.
      if (IsButton(static_cast<LRESULT>(wparam))) {
        Press(window, static_cast<LRESULT>(wparam));
        return 0;
      }
      return std::nullopt;

    case WM_NCLBUTTONUP: {
      const auto part = static_cast<LRESULT>(wparam);
      const bool pressed = IsButton(part) && pressed_ == part;
      Press(window, HTNOWHERE);
      if (!IsButton(part)) {
        return std::nullopt;
      }
      if (pressed) {
        const WPARAM command = part == HTMINBUTTON   ? SC_MINIMIZE
                               : part == HTCLOSE     ? SC_CLOSE
                               : ::IsZoomed(window) ? SC_RESTORE
                                                     : SC_MAXIMIZE;
        ::PostMessageW(window, WM_SYSCOMMAND, command, lparam);
      }
      return 0;
    }

    case WM_NCRBUTTONUP:
      if (wparam == HTCAPTION) {
        ShowMenu(window, {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
        return 0;
      }
      return std::nullopt;
  }
  return std::nullopt;
}

LRESULT TitleBar::Calculate(HWND window, WPARAM wparam, LPARAM lparam) {
  // The first rectangle, either way: the window going in, what's inside its
  // edges coming out. The sides and the bottom stay Windows', with their
  // shadow and the room to take hold of them; the top is all ours.
  RECT* rect =
      wparam == FALSE
          ? reinterpret_cast<RECT*>(lparam)
          : &reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam)->rgrc[0];
  const LONG top = rect->top;
  const LRESULT result =
      ::DefWindowProcW(window, WM_NCCALCSIZE, wparam, lparam);
  if (result != 0) {
    return result;
  }
  rect->top = top;
  if (::IsZoomed(window)) {
    rect->top += Overhang(window);
    // A taskbar that hides itself comes back only when a window leaves it a
    // little room to be reached.
    MONITORINFO monitor = {};
    monitor.cbSize = sizeof(monitor);
    if (::GetMonitorInfoW(
            ::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
            &monitor)) {
      const auto hides = [&monitor](UINT edge) {
        APPBARDATA bar = {};
        bar.cbSize = sizeof(bar);
        bar.uEdge = edge;
        bar.rc = monitor.rcMonitor;
        return ::SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &bar) != 0;
      };
      constexpr LONG kRoom = 2;
      if (hides(ABE_BOTTOM)) {
        rect->bottom -= kRoom;
      } else if (hides(ABE_TOP)) {
        rect->top += kRoom;
      } else if (hides(ABE_LEFT)) {
        rect->left += kRoom;
      } else if (hides(ABE_RIGHT)) {
        rect->right -= kRoom;
      }
    }
  }
  return 0;
}

LRESULT TitleBar::HitTest(HWND window, LPARAM lparam) {
  const LRESULT theirs =
      ::DefWindowProcW(window, WM_NCHITTEST, 0, lparam);
  if (theirs != HTCLIENT) {
    return theirs;  // The other three sides.
  }
  POINT at = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
  ::ScreenToClient(window, &at);
  if (at.y >= Height(window)) {
    return HTCLIENT;
  }
  if (!::IsZoomed(window) && at.y < Px(window, kResizeEdge)) {
    RECT client;
    ::GetClientRect(window, &client);
    const int corner = Px(window, kResizeEdge * 2);
    return at.x < corner                  ? HTTOPLEFT
           : at.x >= client.right - corner ? HTTOPRIGHT
                                           : HTTOP;
  }
  for (const LRESULT part : {HTMINBUTTON, HTMAXBUTTON, HTCLOSE}) {
    const RECT button = ButtonRect(window, part);
    if (at.x >= button.left && at.x < button.right) {
      return part;
    }
  }
  return HTCAPTION;
}

RECT TitleBar::ButtonRect(HWND window, LRESULT part) const {
  RECT client;
  ::GetClientRect(window, &client);
  const int width = Px(window, kButton);
  const int from_right = part == HTCLOSE ? 1 : part == HTMAXBUTTON ? 2 : 3;
  const LONG left = client.right - from_right * width;
  return {left, 0, left + width, Height(window)};
}

void TitleBar::Hover(HWND window, LRESULT part) {
  if (part != HTNOWHERE) {
    TRACKMOUSEEVENT track = {};
    track.cbSize = sizeof(track);
    track.dwFlags = TME_LEAVE | TME_NONCLIENT;
    track.hwndTrack = window;
    ::TrackMouseEvent(&track);
  }
  if (!IsButton(part)) {
    part = HTNOWHERE;
  }
  if (part != hovered_) {
    hovered_ = part;
    Redraw(window);
  }
}

void TitleBar::Press(HWND window, LRESULT part) {
  if (part != pressed_) {
    pressed_ = part;
    Redraw(window);
  }
}

void TitleBar::Redraw(HWND window) const {
  RECT bar;
  ::GetClientRect(window, &bar);
  bar.bottom = std::min<LONG>(bar.bottom, Height(window));
  ::InvalidateRect(window, &bar, FALSE);
}

void TitleBar::Paint(HWND window) {
  PAINTSTRUCT paint;
  HDC dc = ::BeginPaint(window, &paint);
  RECT client;
  ::GetClientRect(window, &client);
  const int width = client.right;
  const int height = std::min<int>(client.bottom, Height(window));
  if (dc != nullptr && width > 0 && height > 0 &&
      paint.rcPaint.top < height) {
    // In one go, so nothing flickers.
    HDC memory = ::CreateCompatibleDC(dc);
    HBITMAP bitmap = ::CreateCompatibleBitmap(dc, width, height);
    if (memory != nullptr && bitmap != nullptr) {
      HGDIOBJ before = ::SelectObject(memory, bitmap);
      Draw(window, memory, width, height);
      ::BitBlt(dc, 0, 0, width, height, memory, 0, 0, SRCCOPY);
      ::SelectObject(memory, before);
    }
    if (bitmap != nullptr) {
      ::DeleteObject(bitmap);
    }
    if (memory != nullptr) {
      ::DeleteDC(memory);
    }
  }
  ::EndPaint(window, &paint);
}

void TitleBar::Draw(HWND window, HDC dc, int width, int height) const {
  Colors c = colors_;
  if (HighContrast()) {
    c.bar = ::GetSysColor(active_ ? COLOR_ACTIVECAPTION : COLOR_INACTIVECAPTION);
    c.text = ::GetSysColor(active_ ? COLOR_CAPTIONTEXT
                                   : COLOR_INACTIVECAPTIONTEXT);
    c.quiet = c.text;
    c.hover = ::GetSysColor(COLOR_BTNFACE);
    c.press = c.hover;
  }
  const RECT all = {0, 0, width, height};
  ::SetDCBrushColor(dc, c.bar);
  ::FillRect(dc, &all, static_cast<HBRUSH>(::GetStockObject(DC_BRUSH)));

  // The logo.
  const int icon = Px(window, 18);
  int x = Px(window, 14);
  HICON logo = static_cast<HICON>(
      ::LoadImageW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON),
                   IMAGE_ICON, icon, icon, 0));
  if (logo != nullptr) {
    ::DrawIconEx(dc, x, (height - icon) / 2, logo, icon, icon, 0, nullptr,
                 DI_NORMAL);
    ::DestroyIcon(logo);
  }
  x += icon + Px(window, 10);

  // The name, and the company in quieter letters where there's room.
  HFONT font = ::CreateFontW(
      -Px(window, 13), 0, 0, 0, FW_MEDIUM, FALSE, FALSE, FALSE,
      DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
      CLEARTYPE_NATURAL_QUALITY, DEFAULT_PITCH | FF_SWISS,
      own_font_ ? L"Geist Medium" : L"Segoe UI");
  if (font != nullptr) {
    HGDIOBJ before = ::SelectObject(dc, font);
    ::SetBkMode(dc, TRANSPARENT);
    const LONG end = ButtonRect(window, HTMINBUTTON).left - Px(window, 8);
    const auto say = [&](const wchar_t* words, COLORREF color) {
      SIZE size = {};
      ::GetTextExtentPoint32W(dc, words, ::lstrlenW(words), &size);
      if (x + size.cx > end) {
        return;
      }
      RECT place = {x, 0, end, height};
      ::SetTextColor(dc, color);
      ::DrawTextW(dc, words, -1, &place,
                  DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
      x += size.cx + Px(window, 10);
    };
    say(kName, active_ ? c.text : c.quiet);
    say(kCompany, c.quiet);
    ::SelectObject(dc, before);
    ::DeleteObject(font);
  }

  // The buttons: a soft rounded patch behind the one under the pointer.
  if (gdiplus_ != 0) {
    Gdiplus::Graphics g(dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHalf);
    for (const LRESULT part : {HTMINBUTTON, HTMAXBUTTON, HTCLOSE}) {
      const RECT r = ButtonRect(window, part);
      const bool over = hovered_ == part;
      const bool held = over && pressed_ == part;
      COLORREF mark = active_ || over ? c.text : c.quiet;
      if (over) {
        COLORREF patch = held ? c.press : c.hover;
        if (part == HTCLOSE) {
          patch = held ? kClosePressed : kClose;
          mark = RGB(255, 255, 255);
        }
        const auto left = static_cast<Gdiplus::REAL>(r.left + Px(window, 4));
        const auto top = static_cast<Gdiplus::REAL>(Px(window, 4));
        const auto w =
            static_cast<Gdiplus::REAL>(r.right - r.left - Px(window, 8));
        const auto h = static_cast<Gdiplus::REAL>(height - Px(window, 8));
        const auto d = static_cast<Gdiplus::REAL>(Px(window, 12));
        Gdiplus::GraphicsPath path;
        path.AddArc(left, top, d, d, 180, 90);
        path.AddArc(left + w - d, top, d, d, 270, 90);
        path.AddArc(left + w - d, top + h - d, d, d, 0, 90);
        path.AddArc(left, top + h - d, d, d, 90, 90);
        path.CloseFigure();
        Gdiplus::SolidBrush brush(Solid(patch));
        g.FillPath(&brush, &path);
      }
      // The mark, ten by ten, on whole pixels so its lines are sharp.
      const int size = Px(window, 10);
      const int thick = std::max(1, Px(window, 1));
      const int l = (r.left + r.right - size) / 2;
      const int t = (height - size) / 2;
      Gdiplus::SolidBrush brush(Solid(mark));
      const auto box = [&](int bx, int by, int bs) {
        g.FillRectangle(&brush, bx, by, bs, thick);
        g.FillRectangle(&brush, bx, by + bs - thick, bs, thick);
        g.FillRectangle(&brush, bx, by + thick, thick, bs - 2 * thick);
        g.FillRectangle(&brush, bx + bs - thick, by + thick, thick,
                        bs - 2 * thick);
      };
      if (part == HTMINBUTTON) {
        g.FillRectangle(&brush, l, t + size / 2, size, thick);
      } else if (part == HTCLOSE) {
        Gdiplus::Pen pen(Solid(mark),
                         static_cast<Gdiplus::REAL>(thick) * 1.1f);
        pen.SetStartCap(Gdiplus::LineCapRound);
        pen.SetEndCap(Gdiplus::LineCapRound);
        const auto x0 = static_cast<Gdiplus::REAL>(l);
        const auto y0 = static_cast<Gdiplus::REAL>(t);
        const auto s = static_cast<Gdiplus::REAL>(size);
        g.DrawLine(&pen, x0, y0, x0 + s, y0 + s);
        g.DrawLine(&pen, x0 + s, y0, x0, y0 + s);
      } else if (::IsZoomed(window)) {
        // Two boxes, the one behind only where it shows.
        const int step = std::max(2, Px(window, 2));
        const int s = size - step;
        box(l, t + step, s);
        g.FillRectangle(&brush, l + step, t, s, thick);
        g.FillRectangle(&brush, l + size - thick, t + thick, thick,
                        s - thick);
      } else {
        box(l, t, size);
      }
    }
  }
}

void TitleBar::ShowMenu(HWND window, POINT at) const {
  HMENU menu = ::GetSystemMenu(window, FALSE);
  if (menu == nullptr) {
    return;
  }
  const bool zoomed = ::IsZoomed(window) != FALSE;
  const auto allow = [menu](UINT item, bool on) {
    ::EnableMenuItem(menu, item,
                     MF_BYCOMMAND | (on ? MF_ENABLED : MF_GRAYED));
  };
  allow(SC_RESTORE, zoomed);
  allow(SC_MOVE, !zoomed);
  allow(SC_SIZE, !zoomed);
  allow(SC_MAXIMIZE, !zoomed);
  allow(SC_MINIMIZE, true);
  allow(SC_CLOSE, true);
  ::SetMenuDefaultItem(menu, SC_CLOSE, FALSE);
  const UINT chosen = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, at.x, at.y, 0, window, nullptr);
  if (chosen != 0) {
    ::PostMessageW(window, WM_SYSCOMMAND, chosen, 0);
  }
}
