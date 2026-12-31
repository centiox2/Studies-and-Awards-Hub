#include "taskbar_badge.h"

#include <objidl.h>
#include <shobjidl.h>

#include <algorithm>
#include <memory>
#include <string>

// GDI+ expects min and max, which this project keeps out of windows.h.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#pragma warning(push)
#pragma warning(disable : 4458)
#include <gdiplus.h>
#pragma warning(pop)

namespace {

// The mark as an icon, for its owner to destroy; null when it can't be
// drawn.
HICON Draw(const std::wstring& text, COLORREF color, int size) {
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token = 0;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok) {
    return nullptr;
  }
  HICON icon = nullptr;
  // (Its own block: GDI+ things go before GDI+ is shut down.)
  {
    Gdiplus::Bitmap picture(size, size, PixelFormat32bppARGB);
    Gdiplus::Graphics g(&picture);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAlias);
    const Gdiplus::SolidBrush disc(Gdiplus::Color(
        255, GetRValue(color), GetGValue(color), GetBValue(color)));
    const auto side = static_cast<Gdiplus::REAL>(size);
    g.FillEllipse(&disc, 0.0f, 0.0f, side - 0.5f, side - 0.5f);
    const Gdiplus::FontFamily family(L"Segoe UI");
    const Gdiplus::Font font(&family, side * (text.size() > 1 ? 0.56f : 0.7f),
                             Gdiplus::FontStyleBold, Gdiplus::UnitPixel);
    Gdiplus::StringFormat middle(Gdiplus::StringFormat::GenericTypographic());
    middle.SetAlignment(Gdiplus::StringAlignmentCenter);
    middle.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    const Gdiplus::SolidBrush white(Gdiplus::Color(255, 255, 255, 255));
    g.DrawString(text.c_str(), static_cast<INT>(text.size()), &font,
                 Gdiplus::RectF(0.0f, 0.0f, side - 0.5f, side - 0.5f), &middle,
                 &white);
    if (picture.GetHICON(&icon) != Gdiplus::Ok) {
      icon = nullptr;
    }
  }
  Gdiplus::GdiplusShutdown(token);
  return icon;
}

}  // namespace

UINT TaskbarBadge::ButtonCreatedMessage() {
  static const UINT message = ::RegisterWindowMessageW(L"TaskbarButtonCreated");
  return message;
}

void TaskbarBadge::Set(HWND window, int count, COLORREF color) {
  count = std::clamp(count, 0, 10);
  if (count == count_ && color == color_) {
    return;
  }
  count_ = count;
  color_ = color;
  PutAgain(window);
}

void TaskbarBadge::PutAgain(HWND window) {
  if (window == nullptr) {
    return;
  }
  ITaskbarList3* taskbar = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_TaskbarList, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&taskbar)))) {
    return;
  }
  if (SUCCEEDED(taskbar->HrInit())) {
    HICON icon = nullptr;
    std::wstring says;
    if (count_ > 0) {
      const std::wstring text =
          count_ > 9 ? L"9+" : std::to_wstring(count_);
      // Drawn at twice the size it shows, so it stays sharp on any screen.
      icon = Draw(text, color_,
                  2 * ::GetSystemMetricsForDpi(SM_CXSMICON,
                                               ::GetDpiForWindow(window)));
      says = text + L" new";
    }
    taskbar->SetOverlayIcon(window, icon, says.c_str());
    // Windows keeps its own copy.
    if (icon != nullptr) {
      ::DestroyIcon(icon);
    }
  }
  taskbar->Release();
}
