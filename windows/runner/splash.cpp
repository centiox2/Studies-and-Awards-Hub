#include "splash.h"

#include <dwmapi.h>
#include <objidl.h>

#include <algorithm>
#include <cmath>
#include <cstring>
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

#ifndef FLUTTER_VERSION
#define FLUTTER_VERSION ""
#endif

namespace {

// resources/splash.png is twice this size: the card (560 by 320) with room
// round it for its shadow.
constexpr int kWidth = 616;
constexpr int kHeight = 376;
constexpr int kEdge = 28;

constexpr double kFadeMs = 180;
// However the start goes, it never stays longer.
constexpr double kLongestMs = 45000;

// Milliseconds, finer than a frame (GetTickCount64 moves 16 at a time, which
// makes even drawing look uneven).
double Now() {
  static const double per_ms = [] {
    LARGE_INTEGER f;
    ::QueryPerformanceFrequency(&f);
    return static_cast<double>(f.QuadPart) / 1000.0;
  }();
  LARGE_INTEGER t;
  ::QueryPerformanceCounter(&t);
  return static_cast<double>(t.QuadPart) / per_ms;
}

// Waits for the screen's next frame, so each step of the line is shown once
// and for equally long. Where Windows can't say (a remote desktop), about 60
// a second.
void WaitForFrame(double drawn) {
  const HRESULT waited = ::DwmFlush();
  if (FAILED(waited) || Now() - drawn < 3) {
    ::Sleep(15);
  }
}

// The picture in the program itself.
std::unique_ptr<Gdiplus::Bitmap> LoadPicture() {
  HMODULE module = ::GetModuleHandleW(nullptr);
  HRSRC found =
      ::FindResourceW(module, MAKEINTRESOURCEW(IDR_SPLASH), RT_RCDATA);
  if (found == nullptr) {
    return nullptr;
  }
  const DWORD size = ::SizeofResource(module, found);
  HGLOBAL loaded = ::LoadResource(module, found);
  const void* bytes = loaded == nullptr ? nullptr : ::LockResource(loaded);
  if (bytes == nullptr || size == 0) {
    return nullptr;
  }
  HGLOBAL copy = ::GlobalAlloc(GMEM_MOVEABLE, size);
  if (copy == nullptr) {
    return nullptr;
  }
  void* to = ::GlobalLock(copy);
  if (to == nullptr) {
    ::GlobalFree(copy);
    return nullptr;
  }
  std::memcpy(to, bytes, size);
  ::GlobalUnlock(copy);
  IStream* stream = nullptr;
  if (FAILED(::CreateStreamOnHGlobal(copy, TRUE, &stream))) {
    ::GlobalFree(copy);
    return nullptr;
  }
  auto picture = std::make_unique<Gdiplus::Bitmap>(stream);
  stream->Release();  // The picture keeps it as long as it needs it.
  if (picture->GetLastStatus() != Gdiplus::Ok) {
    return nullptr;
  }
  return picture;
}

// Draws the window's frames into one picture Windows shows as it is, see-
// through edges included.
class Card {
 public:
  Card(Gdiplus::Bitmap* picture, double scale)
      : scale_(scale), width_(Px(kWidth)), height_(Px(kHeight)) {
    screen_ = ::GetDC(nullptr);
    memory_ = ::CreateCompatibleDC(screen_);
    BITMAPINFO info = {};
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = width_;
    info.bmiHeader.biHeight = -height_;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    bitmap_ = ::CreateDIBSection(memory_, &info, DIB_RGB_COLORS, &bits_,
                                 nullptr, 0);
    if (bitmap_ == nullptr) {
      return;
    }
    before_ = ::SelectObject(memory_, bitmap_);
    frame_ = std::make_unique<Gdiplus::Bitmap>(
        width_, height_, width_ * 4, PixelFormat32bppPARGB,
        static_cast<BYTE*>(bits_));
    Gdiplus::Graphics g(frame_.get());
    g.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
    g.SetPixelOffsetMode(Gdiplus::PixelOffsetModeHighQuality);
    g.Clear(Gdiplus::Color(0, 0, 0, 0));
    g.DrawImage(picture, Gdiplus::Rect(0, 0, width_, height_));
    DrawWords(g);
    ready_ = true;
  }

  ~Card() {
    frame_ = nullptr;
    if (before_ != nullptr) {
      ::SelectObject(memory_, before_);
    }
    if (bitmap_ != nullptr) {
      ::DeleteObject(bitmap_);
    }
    ::DeleteDC(memory_);
    ::ReleaseDC(nullptr, screen_);
  }

  Card(const Card&) = delete;
  Card& operator=(const Card&) = delete;

  bool ready() const { return ready_; }
  int width() const { return width_; }
  int height() const { return height_; }

  // [ms]: how long it has been open. [shown]: 0 (gone) to 1.
  void Paint(HWND window, double ms, double shown) {
    DrawLine(ms);
    ::GdiFlush();
    POINT from = {0, 0};
    SIZE size = {width_, height_};
    BLENDFUNCTION blend = {};
    blend.BlendOp = AC_SRC_OVER;
    blend.SourceConstantAlpha =
        static_cast<BYTE>(std::clamp(shown, 0.0, 1.0) * 255);
    blend.AlphaFormat = AC_SRC_ALPHA;
    // Once it's all there, only the line is sent.
    const bool whole = blend.SourceConstantAlpha != shown_;
    shown_ = blend.SourceConstantAlpha;
    UPDATELAYEREDWINDOWINFO info = {};
    info.cbSize = sizeof(info);
    info.hdcDst = screen_;
    info.psize = &size;
    info.hdcSrc = memory_;
    info.pptSrc = &from;
    info.pblend = &blend;
    info.dwFlags = ULW_ALPHA;
    info.prcDirty = whole ? nullptr : &line_;
    ::UpdateLayeredWindowIndirect(window, &info);
  }

 private:
  int Px(double v) const { return static_cast<int>(std::lround(v * scale_)); }

  void DrawWords(Gdiplus::Graphics& g) {
    const std::string raw = FLUTTER_VERSION;
    // "3.43.0+97": the part people know.
    const std::string shown = raw.substr(0, raw.find('+'));
    std::wstring words = L"Starting";
    if (!shown.empty()) {
      words = L"Version " + std::wstring(shown.begin(), shown.end());
    }
    Gdiplus::FontFamily family(L"Segoe UI");
    Gdiplus::Font font(&family, static_cast<Gdiplus::REAL>(12 * scale_),
                       Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
    Gdiplus::SolidBrush brush(Gdiplus::Color(255, 185, 195, 217));
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
    g.DrawString(words.c_str(), -1, &font,
                 Gdiplus::PointF(
                     static_cast<Gdiplus::REAL>((kEdge + 38) * scale_),
                     static_cast<Gdiplus::REAL>((kEdge + 256) * scale_)),
                 &brush);
  }

  // A gold light gliding along a thin track under the version, always at the
  // same speed, its ends fading out. It's placed between pixels, so it never
  // moves in steps.
  void DrawLine(double ms) {
    const auto left = static_cast<Gdiplus::REAL>(Px(kEdge + 41));
    const auto top = static_cast<Gdiplus::REAL>(Px(kEdge + 282));
    const auto width = static_cast<Gdiplus::REAL>(Px(176));
    const auto height =
        static_cast<Gdiplus::REAL>(std::max(2, Px(2.5)));
    Gdiplus::Graphics g(frame_.get());
    const Gdiplus::RectF track(left, top, width, height);
    line_ = {static_cast<LONG>(left), static_cast<LONG>(top),
             static_cast<LONG>(left + width), static_cast<LONG>(top + height)};
    // Over the line before, on the card's own navy.
    Gdiplus::SolidBrush navy(Gdiplus::Color(255, 0, 26, 69));
    Gdiplus::SolidBrush dim(Gdiplus::Color(46, 255, 255, 255));
    g.FillRectangle(&navy, track);
    g.FillRectangle(&dim, track);
    const double t = std::fmod(ms, 1300.0) / 1300.0;
    const auto piece = static_cast<Gdiplus::REAL>(0.55 * width);
    const auto from =
        left - piece + static_cast<Gdiplus::REAL>(t) * (width + piece);
    const Gdiplus::Color clear(0, 245, 180, 0);
    // A little wider than what's drawn: a gradient repeats at its edge.
    Gdiplus::LinearGradientBrush light(
        Gdiplus::PointF(from - 1, top), Gdiplus::PointF(from + piece + 1, top),
        clear, clear);
    const Gdiplus::Color colors[] = {clear, Gdiplus::Color(255, 245, 180, 0),
                                     Gdiplus::Color(255, 255, 205, 70), clear};
    const Gdiplus::REAL places[] = {0.0f, 0.5f, 0.8f, 1.0f};
    light.SetInterpolationColors(colors, places, 4);
    g.SetClip(track);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.FillRectangle(&light, from, top, piece, height);
  }

  const double scale_;
  const int width_;
  const int height_;
  HDC screen_ = nullptr;
  HDC memory_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  HGDIOBJ before_ = nullptr;
  void* bits_ = nullptr;
  // Where the line is, and how much of the card showed last.
  RECT line_ = {};
  int shown_ = -1;
  std::unique_ptr<Gdiplus::Bitmap> frame_;
  bool ready_ = false;
};

void Run(const std::atomic<bool>& closing) {
  HINSTANCE instance = ::GetModuleHandleW(nullptr);
  constexpr wchar_t kClass[] = L"SAHUB_SPLASH";
  WNDCLASSW window_class = {};
  window_class.lpfnWndProc = ::DefWindowProcW;
  window_class.hInstance = instance;
  window_class.lpszClassName = kClass;
  window_class.hCursor = ::LoadCursorW(nullptr, IDC_APPSTARTING);
  ::RegisterClassW(&window_class);

  // On the main screen, where the app opens too.
  MONITORINFO monitor = {};
  monitor.cbSize = sizeof(monitor);
  ::GetMonitorInfoW(::MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY),
                    &monitor);
  // No button on the taskbar: the app's own window brings one.
  HWND window = ::CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kClass, L"S&A Hub",
      WS_POPUP, monitor.rcWork.left, monitor.rcWork.top, 0, 0, nullptr,
      nullptr, instance, nullptr);
  if (window == nullptr) {
    return;
  }
  {
    auto picture = LoadPicture();
    const double scale = ::GetDpiForWindow(window) / 96.0;
    std::unique_ptr<Card> card;
    if (picture != nullptr) {
      card = std::make_unique<Card>(picture.get(), scale);
      picture = nullptr;
    }
    if (card != nullptr && card->ready() && !closing) {
      const double opened = Now();
      card->Paint(window, 0, 0);
      // Not ShowWindow: the first call of it takes how the shortcut asks
      // for the app's window to open (maximised), which is not for this.
      ::SetWindowPos(
          window, HWND_TOP,
          monitor.rcWork.left +
              (monitor.rcWork.right - monitor.rcWork.left - card->width()) / 2,
          monitor.rcWork.top +
              (monitor.rcWork.bottom - monitor.rcWork.top - card->height()) / 2,
          0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
      double left = 0;
      bool open = true;
      while (open) {
        MSG message;
        while (::PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
          ::DispatchMessageW(&message);
        }
        const double now = Now();
        if (left == 0 && (closing || now - opened > kLongestMs)) {
          left = now;
        }
        const double in = (now - opened) / kFadeMs;
        const double out = left == 0 ? 1 : 1 - (now - left) / kFadeMs;
        open = out > 0;
        if (open) {
          card->Paint(window, now - opened, std::min(in, out));
          WaitForFrame(now);
        }
      }
    }
  }
  ::DestroyWindow(window);
  ::UnregisterClassW(kClass, instance);
}

}  // namespace

Splash::~Splash() {
  Close();
  if (thread_.joinable()) {
    thread_.join();
  }
}

void Splash::Show() {
  if (thread_.joinable()) {
    return;
  }
  thread_ = std::thread([this]() {
    // Drawing takes next to nothing, but it has to come on time while the
    // app is busy starting.
    ::SetThreadPriority(::GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) {
      return;
    }
    Run(closing_);
    Gdiplus::GdiplusShutdown(token);
  });
}
