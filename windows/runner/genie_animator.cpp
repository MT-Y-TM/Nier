#include "genie_animator.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace {

constexpr double kPi = 3.14159265358979323846;

double Clamp01(double v) { return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v); }

double Lerp(double a, double b, double t) { return a + (b - a) * t; }

double EaseInOutCubic(double t) {
  return t < 0.5 ? 4.0 * t * t * t : 1.0 - std::pow(-2.0 * t + 2.0, 3.0) / 2.0;
}

double EaseOutCubic(double t) {
  const double inv = 1.0 - t;
  return 1.0 - inv * inv * inv;
}

double EaseOutQuint(double t) {
  const double inv = 1.0 - t;
  return 1.0 - inv * inv * inv * inv * inv;
}

double EaseInCubic(double t) { return t * t * t; }

LRESULT CALLBACK GenieOverlayWndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_TIMER) {
    auto* self =
        reinterpret_cast<GenieAnimator*>(GetWindowLongPtr(hwnd, GWLP_USERDATA));
    if (self != nullptr) {
      self->OnTimerTick();
    }
    return 0;
  }
  return DefWindowProc(hwnd, msg, wp, lp);
}

void EnsureOverlayClassRegistered() {
  static bool registered = false;
  if (registered) return;
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(WNDCLASSEXW);
  wc.lpfnWndProc = GenieOverlayWndProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"NierGenieOverlay";
  RegisterClassExW(&wc);
  registered = true;
}

RECT GetMonitorBounds(HWND hwnd) {
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (GetMonitorInfo(monitor, &mi)) {
    return mi.rcMonitor;
  }
  RECT fallback{};
  GetWindowRect(hwnd, &fallback);
  return fallback;
}

RECT GetWorkArea(HWND hwnd) {
  HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (GetMonitorInfo(monitor, &mi)) {
    return mi.rcWork;
  }
  RECT fallback{};
  GetWindowRect(hwnd, &fallback);
  return fallback;
}

inline uint32_t PackPremul(uint32_t r, uint32_t g, uint32_t b, uint32_t a) {
  const uint32_t pr = (r * a) / 255;
  const uint32_t pg = (g * a) / 255;
  const uint32_t pb = (b * a) / 255;
  return (a << 24) | (pr << 16) | (pg << 8) | pb;
}

}  // namespace

GenieAnimator::~GenieAnimator() {
  ReleaseOverlay();
  if (last_pixels_) {
    delete[] last_pixels_;
    last_pixels_ = nullptr;
  }
}

void GenieAnimator::SaveLastFrame(const RECT& rect) {
  if (!src_pixels_ || src_w_ <= 0 || src_h_ <= 0) return;
  if (last_pixels_) {
    delete[] last_pixels_;
    last_pixels_ = nullptr;
  }
  const size_t count = static_cast<size_t>(src_w_) * static_cast<size_t>(src_h_);
  last_pixels_ = new uint32_t[count];
  std::memcpy(last_pixels_, src_pixels_, count * sizeof(uint32_t));
  last_w_ = src_w_;
  last_h_ = src_h_;
  last_rect_ = rect;
}

bool GenieAnimator::CaptureWindow(HWND target_hwnd, const RECT& rect) {
  const int w = rect.right - rect.left;
  const int h = rect.bottom - rect.top;
  if (w <= 0 || h <= 0) return false;

  HDC screen_dc = GetDC(nullptr);
  if (!screen_dc) return false;
  HDC cap_dc = CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = w;
  bmi.bmiHeader.biHeight = -h;  // top-down BGRA
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP bmp =
      CreateDIBSection(cap_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!bmp || !bits) {
    if (bmp) DeleteObject(bmp);
    DeleteDC(cap_dc);
    ReleaseDC(nullptr, screen_dc);
    return false;
  }

  HGDIOBJ old = SelectObject(cap_dc, bmp);
  const BOOL ok = PrintWindow(target_hwnd, cap_dc, PW_RENDERFULLCONTENT);
  if (!ok) {
    BitBlt(cap_dc, 0, 0, w, h, screen_dc, rect.left, rect.top, SRCCOPY);
  }
  GdiFlush();

  src_w_ = w;
  src_h_ = h;
  const size_t count = static_cast<size_t>(w) * static_cast<size_t>(h);
  src_pixels_ = new uint32_t[count];
  std::memcpy(src_pixels_, bits, count * sizeof(uint32_t));
  for (size_t i = 0; i < count; ++i) {
    src_pixels_[i] |= 0xFF000000u;
  }

  SelectObject(cap_dc, old);
  DeleteObject(bmp);
  DeleteDC(cap_dc);
  ReleaseDC(nullptr, screen_dc);
  return true;
}

bool GenieAnimator::CreateOverlayWindow(const RECT& bounds) {
  EnsureOverlayClassRegistered();
  overlay_rect_ = bounds;
  overlay_w_ = bounds.right - bounds.left;
  overlay_h_ = bounds.bottom - bounds.top;
  if (overlay_w_ <= 0 || overlay_h_ <= 0) return false;

  overlay_hwnd_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_TRANSPARENT | WS_EX_TOPMOST |
          WS_EX_NOACTIVATE,
      kOverlayClass, L"", WS_POPUP, bounds.left, bounds.top, overlay_w_,
      overlay_h_, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  if (!overlay_hwnd_) return false;
  SetWindowLongPtr(overlay_hwnd_, GWLP_USERDATA,
                   reinterpret_cast<LONG_PTR>(this));

  HDC screen_dc = GetDC(nullptr);
  mem_dc_ = CreateCompatibleDC(screen_dc);
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = overlay_w_;
  bmi.bmiHeader.biHeight = -overlay_h_;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  dib_ = CreateDIBSection(mem_dc_, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, screen_dc);
  if (!dib_ || !bits) return false;

  dst_pixels_ = static_cast<uint32_t*>(bits);
  SelectObject(mem_dc_, dib_);
  ShowWindow(overlay_hwnd_, SW_SHOWNOACTIVATE);
  return true;
}

bool GenieAnimator::Start(HWND target_hwnd,
                          GenieMode mode,
                          const RECT& from_rect,
                          const RECT& to_rect,
                          const RECT* anchor_rect,
                          std::function<void()> on_complete) {
  Cancel();

  const bool is_restore = (mode == GenieMode::kRestoreFromTaskbar ||
                           mode == GenieMode::kRestoreFromTray);
  RECT effective_from = from_rect;
  bool captured = false;

  if (is_restore && last_pixels_ != nullptr && last_w_ > 0 && last_h_ > 0) {
    src_w_ = last_w_;
    src_h_ = last_h_;
    const size_t count =
        static_cast<size_t>(src_w_) * static_cast<size_t>(src_h_);
    src_pixels_ = new uint32_t[count];
    std::memcpy(src_pixels_, last_pixels_, count * sizeof(uint32_t));
    effective_from = last_rect_;
    captured = true;
  } else {
    captured = CaptureWindow(target_hwnd, from_rect);
    if (captured && (mode == GenieMode::kMinimizeToTaskbar ||
                     mode == GenieMode::kCloseToTray)) {
      SaveLastFrame(from_rect);
    }
  }

  if (!captured) {
    if (on_complete) on_complete();
    return false;
  }

  target_hwnd_ = target_hwnd;
  mode_ = mode;
  src_rect_ = effective_from;
  dst_rect_ = to_rect;
  work_area_ = GetWorkArea(target_hwnd);
  has_anchor_ = (anchor_rect != nullptr);
  if (has_anchor_) {
    anchor_rect_ = *anchor_rect;
  }
  on_complete_ = std::move(on_complete);

  switch (mode) {
    case GenieMode::kMaximize:
    case GenieMode::kUnmaximize:
      duration_ms_ = 220;
      break;
    case GenieMode::kCrtOff:
      duration_ms_ = 290;
      break;
    default:
      duration_ms_ = 260;
      break;
  }

  // Build overlay bounds spanning both the source window and the anchor icon
  // (so cross-monitor Genie animations to/from the primary tray never clip at
  // a monitor bezel). Leave 1px uncovered at the top so Windows 11 does NOT
  // treat this overlay as a fullscreen app and trigger Do-Not-Disturb.
  RECT overlay_bounds = work_area_;
  if (mode == GenieMode::kMinimizeToTaskbar ||
      mode == GenieMode::kRestoreFromTaskbar ||
      mode == GenieMode::kCloseToTray ||
      mode == GenieMode::kRestoreFromTray) {
    RECT src_mon = GetMonitorBounds(target_hwnd);
    if (has_anchor_) {
      HMONITOR anchor_mon_h =
          MonitorFromRect(&anchor_rect_, MONITOR_DEFAULTTONEAREST);
      MONITORINFO mi{};
      mi.cbSize = sizeof(MONITORINFO);
      if (GetMonitorInfo(anchor_mon_h, &mi)) {
        UnionRect(&overlay_bounds, &src_mon, &mi.rcMonitor);
      } else {
        UnionRect(&overlay_bounds, &src_mon, &anchor_rect_);
      }
    } else {
      overlay_bounds = src_mon;
    }
  }
  overlay_bounds.top += 1;

  if (!CreateOverlayWindow(overlay_bounds)) {
    auto cb = std::move(on_complete_);
    ReleaseOverlay();
    if (cb) cb();
    return false;
  }

  // Create a cached source DIB for hardware-fast StretchBlt during Accordion
  // maximize/unmaximize (eliminates per-frame CPU bilinear sampling lag).
  if (mode == GenieMode::kMaximize || mode == GenieMode::kUnmaximize) {
    HDC screen_dc = GetDC(nullptr);
    src_dc_ = CreateCompatibleDC(screen_dc);
    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = src_w_;
    bmi.bmiHeader.biHeight = -src_h_;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;
    void* sbits = nullptr;
    src_dib_ = CreateDIBSection(src_dc_, &bmi, DIB_RGB_COLORS, &sbits, nullptr, 0);
    ReleaseDC(nullptr, screen_dc);
    if (src_dib_ && sbits) {
      std::memcpy(sbits, src_pixels_,
                  static_cast<size_t>(src_w_) * static_cast<size_t>(src_h_) *
                      sizeof(uint32_t));
      SelectObject(src_dc_, src_dib_);
    }
  }

  active_ = true;
  start_ms_ = GetTickCount64();
  RenderFrame(0.0);
  SetTimer(overlay_hwnd_, kTimerId, 8, nullptr);
  return true;
}

void GenieAnimator::Cancel() {
  if (!active_) return;
  ReleaseOverlay();
}

void GenieAnimator::OnTimerTick() {
  if (!active_) return;
  const ULONGLONG elapsed = GetTickCount64() - start_ms_;
  const double raw = duration_ms_ == 0
                         ? 1.0
                         : static_cast<double>(elapsed) / duration_ms_;
  if (raw >= 1.0) {
    auto cb = std::move(on_complete_);
    if (cb) cb();
    ReleaseOverlay();
    return;
  }
  RenderFrame(raw);
}

void GenieAnimator::RenderFrame(double raw) {
  if (!dst_pixels_ || !src_pixels_ || overlay_w_ <= 0 || overlay_h_ <= 0) {
    return;
  }
  const size_t total_dst =
      static_cast<size_t>(overlay_w_) * static_cast<size_t>(overlay_h_);
  std::memset(dst_pixels_, 0, total_dst * sizeof(uint32_t));

  if (mode_ == GenieMode::kCrtOff) {
    // Classic CRT TV power-off effect:
    // Phase 1 (0..0.52): vertical squash into a glowing white horizontal line.
    // Phase 2 (0.52..1.0): horizontal collapse into a bright center dot, fade out.
    const double base_l =
        static_cast<double>(src_rect_.left - overlay_rect_.left);
    const double base_r =
        static_cast<double>(src_rect_.right - overlay_rect_.left);
    const double base_t =
        static_cast<double>(src_rect_.top - overlay_rect_.top);
    const double base_b =
        static_cast<double>(src_rect_.bottom - overlay_rect_.top);
    const double cx = (base_l + base_r) * 0.5;
    const double cy = (base_t + base_b) * 0.5;
    const double bw = base_r - base_l;
    const double bh = base_b - base_t;

    const double v_t = Clamp01(raw / 0.52);
    const double h_t = Clamp01((raw - 0.52) / 0.48);

    const double cur_h = std::max(3.0, Lerp(bh, 3.0, EaseInCubic(v_t)));
    const double cur_w =
        raw < 0.52 ? bw : std::max(6.0, Lerp(bw, 6.0, EaseInCubic(h_t)));
    const double glow =
        raw < 0.52 ? EaseInCubic(v_t) * 0.92 : (1.0 - EaseInCubic(h_t) * 0.15);
    const double alpha_f = raw < 0.78 ? 1.0 : Clamp01((1.0 - raw) / 0.22);

    const double xl = cx - cur_w * 0.5;
    const double xr = cx + cur_w * 0.5;
    const double yt = cy - cur_h * 0.5;
    const double yb = cy + cur_h * 0.5;

    const int y0 = std::max(0, static_cast<int>(std::floor(yt)));
    const int y1 = std::min(overlay_h_, static_cast<int>(std::ceil(yb)));
    const int x0 = std::max(0, static_cast<int>(std::floor(xl)));
    const int x1 = std::min(overlay_w_, static_cast<int>(std::ceil(xr)));
    const uint32_t a = static_cast<uint32_t>(alpha_f * 255.0);

    for (int y = y0; y < y1; ++y) {
      const double u = cur_h <= 1.0 ? 0.5 : Clamp01((y - yt) / cur_h);
      const int sy =
          std::clamp(static_cast<int>(u * (src_h_ - 1)), 0, src_h_ - 1);
      const uint32_t* srow = src_pixels_ + static_cast<size_t>(sy) * src_w_;
      uint32_t* drow = dst_pixels_ + static_cast<size_t>(y) * overlay_w_;
      const double inv_w = cur_w <= 1.0 ? 0.0 : (src_w_ - 1) / cur_w;
      for (int x = x0; x < x1; ++x) {
        const int sx =
            std::clamp(static_cast<int>((x - xl) * inv_w), 0, src_w_ - 1);
        const uint32_t px = srow[sx];
        uint32_t r = (px >> 16) & 0xFF;
        uint32_t g = (px >> 8) & 0xFF;
        uint32_t b = px & 0xFF;
        // Blend toward bright CRT phosphor white as beam collapses.
        r = static_cast<uint32_t>(Lerp(r, 255.0, glow));
        g = static_cast<uint32_t>(Lerp(g, 255.0, glow));
        b = static_cast<uint32_t>(Lerp(b, 255.0, glow));
        drow[x] = PackPremul(r, g, b, a);
      }
    }
  } else if (mode_ == GenieMode::kMinimizeToTaskbar ||
             mode_ == GenieMode::kRestoreFromTaskbar ||
             mode_ == GenieMode::kCloseToTray ||
             mode_ == GenieMode::kRestoreFromTray) {
    const bool is_genie_down = (mode_ == GenieMode::kMinimizeToTaskbar ||
                                mode_ == GenieMode::kCloseToTray);
    const double p =
        is_genie_down ? EaseInOutCubic(raw) : (1.0 - EaseInOutCubic(raw));

    const double base_left =
        static_cast<double>(src_rect_.left - overlay_rect_.left);
    const double base_right =
        static_cast<double>(src_rect_.right - overlay_rect_.left);
    const double base_top =
        static_cast<double>(src_rect_.top - overlay_rect_.top);
    const double base_bottom =
        static_cast<double>(src_rect_.bottom - overlay_rect_.top);

    double anchor_left = 0.0;
    double anchor_right = 0.0;
    double anchor_y = static_cast<double>(overlay_h_);
    if (has_anchor_) {
      anchor_left =
          static_cast<double>(anchor_rect_.left - overlay_rect_.left);
      anchor_right =
          static_cast<double>(anchor_rect_.right - overlay_rect_.left);
      anchor_y = static_cast<double>(
          (anchor_rect_.top + anchor_rect_.bottom) * 0.5 - overlay_rect_.top);
    } else {
      const bool to_tray = (mode_ == GenieMode::kCloseToTray ||
                            mode_ == GenieMode::kRestoreFromTray);
      const double ax = to_tray ? static_cast<double>(overlay_w_) - 72.0
                                : static_cast<double>(overlay_w_) * 0.5;
      const double aw = to_tray ? 32.0 : 48.0;
      anchor_left = ax - aw * 0.5;
      anchor_right = ax + aw * 0.5;
    }

    const double bot_t = Clamp01(p / 0.62);
    const double top_t = Clamp01((p - 0.22) / 0.78);
    const double bot_e = EaseOutCubic(bot_t);
    const double top_e = top_t * top_t;

    const double cur_bot_left = Lerp(base_left, anchor_left, bot_e);
    const double cur_bot_right = Lerp(base_right, anchor_right, bot_e);
    const double cur_top_left = Lerp(base_left, anchor_left, top_e);
    const double cur_top_right = Lerp(base_right, anchor_right, top_e);

    const double cur_top_y = Lerp(base_top, anchor_y - 2.0, top_e);
    const double cur_bot_y = Lerp(base_bottom, anchor_y, Clamp01(p * 1.45));

    const double cur_h = cur_bot_y - cur_top_y;
    if (cur_h >= 1.0) {
      const int y0 = std::max(0, static_cast<int>(std::floor(cur_top_y)));
      const int y1 = std::min(overlay_h_, static_cast<int>(std::ceil(cur_bot_y)));
      const double alpha_f = Clamp01(1.0 - std::pow(p, 3.2) * 0.65);

      for (int y = y0; y < y1; ++y) {
        const double u = Clamp01((y - cur_top_y) / cur_h);
        const double bend = 0.5 - 0.5 * std::cos(u * kPi);
        const double xl = Lerp(cur_top_left, cur_bot_left, bend);
        const double xr = Lerp(cur_top_right, cur_bot_right, bend);
        const double row_w = xr - xl;
        if (row_w < 1.0) continue;

        const int sy =
            std::clamp(static_cast<int>(u * (src_h_ - 1)), 0, src_h_ - 1);
        const uint32_t* srow = src_pixels_ + static_cast<size_t>(sy) * src_w_;
        uint32_t* drow = dst_pixels_ + static_cast<size_t>(y) * overlay_w_;

        const int x0 = std::max(0, static_cast<int>(std::floor(xl)));
        const int x1 = std::min(overlay_w_, static_cast<int>(std::ceil(xr)));
        const double inv_row_w = (src_w_ - 1) / row_w;
        const uint32_t a = static_cast<uint32_t>(alpha_f * 255.0);
        for (int x = x0; x < x1; ++x) {
          const int sx = std::clamp(static_cast<int>((x - xl) * inv_row_w), 0,
                                    src_w_ - 1);
          const uint32_t px = srow[sx];
          if (alpha_f >= 0.995) {
            drow[x] = px;
          } else {
            drow[x] = PackPremul((px >> 16) & 0xFF, (px >> 8) & 0xFF,
                                 px & 0xFF, a);
          }
        }
      }
    }
  } else {
    // Maximize / Unmaximize: Accordion-style elastic unfolding using fast GDI
    // StretchBlt (sub-millisecond per frame instead of CPU bilinear loops).
    // Stagger horizontal and vertical curves slightly for an organic liquid
    // accordion feel while keeping both precomputed rects exact.
    const bool is_max = (mode_ == GenieMode::kMaximize);
    auto accordion_spring = [](double t) -> double {
      if (t <= 0.0) return 0.0;
      if (t >= 1.0) return 1.0;
      // Fast critically-bouncy spring approximation (tiny ~1.4% overshoot).
      const double inv = 1.0 - t;
      const double base = 1.0 - inv * inv * inv * inv;
      const double wobble = std::sin(t * kPi) * 0.014 * inv;
      return base + wobble;
    };
    const double t_x = Clamp01(is_max ? (raw - 0.05) / 0.95 : raw / 0.95);
    const double t_y = Clamp01(is_max ? raw / 0.95 : (raw - 0.05) / 0.95);
    const double px = accordion_spring(t_x);
    const double py = accordion_spring(t_y);

    const double src_cx = (src_rect_.left + src_rect_.right) * 0.5;
    const double dst_cx = (dst_rect_.left + dst_rect_.right) * 0.5;
    const double src_cy = (src_rect_.top + src_rect_.bottom) * 0.5;
    const double dst_cy = (dst_rect_.top + dst_rect_.bottom) * 0.5;

    const double cur_cx = Lerp(src_cx, dst_cx, px) - overlay_rect_.left;
    const double cur_cy = Lerp(src_cy, dst_cy, py) - overlay_rect_.top;
    const double cur_w =
        std::max(1.0, Lerp(src_rect_.right - src_rect_.left,
                           dst_rect_.right - dst_rect_.left, px));
    const double cur_h =
        std::max(1.0, Lerp(src_rect_.bottom - src_rect_.top,
                           dst_rect_.bottom - dst_rect_.top, py));

    int x0 = static_cast<int>(std::lround(cur_cx - cur_w * 0.5));
    int y0 = static_cast<int>(std::lround(cur_cy - cur_h * 0.5));
    int w = static_cast<int>(std::lround(cur_w));
    int h = static_cast<int>(std::lround(cur_h));

    if (x0 < 0) {
      w += x0;
      x0 = 0;
    }
    if (y0 < 0) {
      h += y0;
      y0 = 0;
    }
    if (x0 + w > overlay_w_) w = overlay_w_ - x0;
    if (y0 + h > overlay_h_) h = overlay_h_ - y0;

    if (w > 0 && h > 0 && src_dc_ != nullptr) {
      SetStretchBltMode(mem_dc_, COLORONCOLOR);
      StretchBlt(mem_dc_, x0, y0, w, h, src_dc_, 0, 0, src_w_, src_h_,
                 SRCCOPY);
      GdiFlush();
    }
  }

  POINT src_pt{0, 0};
  POINT dst_pt{overlay_rect_.left, overlay_rect_.top};
  SIZE size{overlay_w_, overlay_h_};
  BLENDFUNCTION blend{};
  blend.BlendOp = AC_SRC_OVER;
  blend.BlendFlags = 0;
  blend.SourceConstantAlpha = 255;
  blend.AlphaFormat = AC_SRC_ALPHA;
  UpdateLayeredWindow(overlay_hwnd_, nullptr, &dst_pt, &size, mem_dc_, &src_pt,
                      0, &blend, ULW_ALPHA);
}

void GenieAnimator::ReleaseOverlay() {
  active_ = false;
  if (overlay_hwnd_) {
    KillTimer(overlay_hwnd_, kTimerId);
    DestroyWindow(overlay_hwnd_);
    overlay_hwnd_ = nullptr;
  }
  if (dib_) {
    DeleteObject(dib_);
    dib_ = nullptr;
  }
  if (mem_dc_) {
    DeleteDC(mem_dc_);
    mem_dc_ = nullptr;
  }
  if (src_dib_) {
    DeleteObject(src_dib_);
    src_dib_ = nullptr;
  }
  if (src_dc_) {
    DeleteDC(src_dc_);
    src_dc_ = nullptr;
  }
  dst_pixels_ = nullptr;
  if (src_pixels_) {
    delete[] src_pixels_;
    src_pixels_ = nullptr;
  }
  src_w_ = 0;
  src_h_ = 0;
  on_complete_ = nullptr;
}
