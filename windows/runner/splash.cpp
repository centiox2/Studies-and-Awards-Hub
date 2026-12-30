#include "splash.h"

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

constexpr UINT_PTR kFrameTimer = 1;
constexpr UINT kFrameMs = 33;
constexpr double kFadeMs = 160;
// However the start goes, it never stays longer.
constexpr ULONGLONG kLongestMs = 45000;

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
    ::UpdateLayeredWindow(window, screen_, nullptr, &size, memory_, &from, 0,
                          &blend, ULW_ALPHA);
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

  // A gold piece gliding along a thin track under the version.
  void DrawLine(double ms) {
    const auto left = static_cast<Gdiplus::REAL>((kEdge + 41) * scale_);
    const auto top = static_cast<Gdiplus::REAL>((kEdge + 282) * scale_);
    const auto width = static_cast<Gdiplus::REAL>(176 * scale_);
    const auto height =
        static_cast<Gdiplus::REAL>(std::max(2, Px(2.5)));
    Gdiplus::Graphics g(frame_.get());
    const Gdiplus::RectF track(left, top, width, height);
    // Over the line before, on the card's own navy.
    Gdiplus::SolidBrush navy(Gdiplus::Color(255, 0, 26, 69));
    Gdiplus::SolidBrush dim(Gdiplus::Color(46, 255, 255, 255));
    Gdiplus::SolidBrush gold(Gdiplus::Color(255, 245, 180, 0));
    g.FillRectangle(&navy, track);
    g.FillRectangle(&dim, track);
    const double t = std::fmod(ms, 1500.0) / 1500.0;
    const double eased = t * t * (3 - 2 * t);
    const double piece = 0.38;
    const double from = -piece + eased * (1 + piece);
    const double begin = std::max(0.0, from);
    const double end = std::min(1.0, from + piece);
    if (end > begin) {
      g.FillRectangle(&gold, left + static_cast<Gdiplus::REAL>(begin) * width,
                      top, static_cast<Gdiplus::REAL>(end - begin) * width,
                      height);
    }
  }

  const double scale_;
  const int width_;
  const int height_;
  HDC screen_ = nullptr;
  HDC memory_ = nullptr;
  HBITMAP bitmap_ = nullptr;
  HGDIOBJ before_ = nullptr;
  void* bits_ = nullptr;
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
      const ULONGLONG opened = ::GetTickCount64();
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
      ::SetTimer(window, kFrameTimer, kFrameMs, nullptr);
      ULONGLONG left = 0;
      MSG message;
      while (::GetMessageW(&message, nullptr, 0, 0) > 0) {
        if (message.message != WM_TIMER || message.hwnd != window) {
          ::DispatchMessageW(&message);
          continue;
        }
        const ULONGLONG now = ::GetTickCount64();
        if (left == 0 && (closing || now - opened > kLongestMs)) {
          left = now;
        }
        const double in = static_cast<double>(now - opened) / kFadeMs;
        const double out =
            left == 0 ? 1 : 1 - static_cast<double>(now - left) / kFadeMs;
        if (out <= 0) {
          break;
        }
        card->Paint(window, static_cast<double>(now - opened),
                    std::min(in, out));
      }
      ::KillTimer(window, kFrameTimer);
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
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token = 0;
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) {
      return;
    }
    Run(closing_);
    Gdiplus::GdiplusShutdown(token);
  });
}
