#ifndef RUNNER_GENIE_ANIMATOR_H_
#define RUNNER_GENIE_ANIMATOR_H_

#include <windows.h>

#include <cstdint>
#include <functional>

enum class GenieMode {
  kMinimizeToTaskbar,
  kRestoreFromTaskbar,
  kCloseToTray,
  kRestoreFromTray,
  kMaximize,
  kUnmaximize,
  kCrtOff,
};

// macOS-style Genie (Magic Lamp) + CRT TV power-off window animator.
// Creates a temporary topmost layered overlay only while animating (~250ms),
// then destroys it and frees pixel buffers immediately (zero idle memory/GPU).
class GenieAnimator {
 public:
  GenieAnimator() = default;
  ~GenieAnimator();

  GenieAnimator(const GenieAnimator&) = delete;
  GenieAnimator& operator=(const GenieAnimator&) = delete;

  bool IsAnimating() const { return active_; }

  // Captures the current window frame (or reuses cached frame on restore) and
  // starts the animation. [anchor_rect] is the real taskbar button or tray rect
  // in screen coordinates (optional; defaults to bottom center / bottom right).
  bool Start(HWND target_hwnd,
             GenieMode mode,
             const RECT& from_rect,
             const RECT& to_rect,
             const RECT* anchor_rect,
             std::function<void()> on_complete);

  void Cancel();
  void OnTimerTick();

 private:
  bool CaptureWindow(HWND target_hwnd, const RECT& rect);
  bool CreateOverlayWindow(const RECT& bounds);
  void RenderFrame(double raw);
  void ReleaseOverlay();
  void SaveLastFrame(const RECT& rect);

  HWND overlay_hwnd_ = nullptr;
  HWND target_hwnd_ = nullptr;
  HDC mem_dc_ = nullptr;
  HBITMAP dib_ = nullptr;
  uint32_t* dst_pixels_ = nullptr;
  int overlay_w_ = 0;
  int overlay_h_ = 0;
  RECT overlay_rect_{};

  uint32_t* src_pixels_ = nullptr;
  HDC src_dc_ = nullptr;
  HBITMAP src_dib_ = nullptr;
  int src_w_ = 0;
  int src_h_ = 0;
  RECT src_rect_{};
  RECT dst_rect_{};
  RECT work_area_{};
  bool has_anchor_ = false;
  RECT anchor_rect_{};

  // Cached frame for smooth restore from taskbar/tray when PrintWindow is blank.
  uint32_t* last_pixels_ = nullptr;
  int last_w_ = 0;
  int last_h_ = 0;
  RECT last_rect_{};

  GenieMode mode_ = GenieMode::kMinimizeToTaskbar;
  ULONGLONG start_ms_ = 0;
  DWORD duration_ms_ = 260;
  bool active_ = false;
  std::function<void()> on_complete_;

  static constexpr UINT_PTR kTimerId = 0x4745;
  static constexpr const wchar_t* kOverlayClass = L"NierGenieOverlay";
};

#endif  // RUNNER_GENIE_ANIMATOR_H_
