#include "flutter_window.h"
#include "genie_animator.h"

#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>
#include <UIAutomation.h>
#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#pragma comment(lib, "dwmapi.lib")

#include <cstdlib>
#include <fstream>
#include <string>

namespace {
// Undocumented non-client paint messages that USER32 can send even when the
// standard caption has been removed. If they reach DefWindowProc they can draw
// the native caption/frame on top of a custom title bar for a frame.
constexpr UINT kMsgNcUahDrawCaption = 0x00AE;
constexpr UINT kMsgNcUahDrawFrame = 0x00AF;
constexpr UINT_PTR kResizeDebounceTimerId = 0x5244;
constexpr UINT kResizeDebounceMs = 140;

bool g_custom_title_bar = false;
bool g_hide_on_close = false;
bool g_force_quit = false;
bool g_anim_follow_cursor = false;
flutter::MethodChannel<flutter::EncodableValue>* g_window_channel = nullptr;
int g_corner_tl = 0;
int g_corner_tr = 0;
int g_corner_bl = 0;
int g_corner_br = 0;

void ApplyWindowCornerRegion(HWND hwnd);

GenieAnimator g_genie;
bool g_anim_is_maximized = false;
bool g_has_saved_normal_rect = false;
bool g_was_hidden_to_tray = false;
bool g_was_minimized = false;
bool g_has_last_taskbar_rect = false;
bool g_suppress_restore_anim = false;
RECT g_saved_normal_rect{};
RECT g_last_taskbar_rect{};

void SetWindowOpacity(HWND hwnd, BYTE alpha) {
  LONG_PTR ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE);
  if (alpha >= 255) {
    if ((ex & WS_EX_LAYERED) != 0) {
      SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
      SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex & ~WS_EX_LAYERED);
    }
    return;
  }
  if ((ex & WS_EX_LAYERED) == 0) {
    SetWindowLongPtr(hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED);
  }
  SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
}

std::wstring GetWindowBoundsPath() {
  wchar_t exe_path[MAX_PATH] = {0};
  if (GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) return L"";
  std::wstring exe_dir(exe_path);
  const size_t slash = exe_dir.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return L"";
  exe_dir.erase(slash);
  return exe_dir + L"\\data\\core-win\\window_bounds.txt";
}

void SaveWindowBounds(HWND hwnd) {
  WINDOWPLACEMENT wp{};
  wp.length = sizeof(WINDOWPLACEMENT);
  if (!GetWindowPlacement(hwnd, &wp)) return;
  const RECT& rc =
      (g_anim_is_maximized && g_has_saved_normal_rect) ? g_saved_normal_rect
                                                       : wp.rcNormalPosition;
  const int w = rc.right - rc.left;
  const int h = rc.bottom - rc.top;
  if (w < 300 || h < 300) return;

  const std::wstring path = GetWindowBoundsPath();
  if (path.empty()) return;
  std::ofstream out(path, std::ios::trunc);
  if (out.is_open()) {
    out << rc.left << ' ' << rc.top << ' ' << w << ' ' << h << '\n';
  }
}

void RestoreWindowBounds(HWND hwnd) {
  const std::wstring path = GetWindowBoundsPath();
  if (path.empty()) return;
  std::ifstream in(path);
  int left = 0, top = 0, w = 0, h = 0;
  if (!(in >> left >> top >> w >> h) || w < 300 || h < 300) return;

  RECT desired{left, top, left + w, top + h};
  HMONITOR monitor = MonitorFromRect(&desired, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (GetMonitorInfo(monitor, &mi)) {
    const int mw = mi.rcWork.right - mi.rcWork.left;
    const int mh = mi.rcWork.bottom - mi.rcWork.top;
    if (w > mw) w = mw;
    if (h > mh) h = mh;
    if (left < mi.rcWork.left) left = mi.rcWork.left;
    if (top < mi.rcWork.top) top = mi.rcWork.top;
    if (left + w > mi.rcWork.right) left = mi.rcWork.right - w;
    if (top + h > mi.rcWork.bottom) top = mi.rcWork.bottom - h;
  }
  SetWindowPos(hwnd, nullptr, left, top, w, h, SWP_NOZORDER | SWP_NOACTIVATE);
  g_saved_normal_rect = RECT{left, top, left + w, top + h};
  g_has_saved_normal_rect = true;
}

bool FindTrayRect(RECT* out) {
  HWND taskbar = FindWindowW(L"Shell_TrayWnd", nullptr);
  if (!taskbar) return false;
  HWND tray = FindWindowExW(taskbar, nullptr, L"TrayNotifyWnd", nullptr);
  if (tray && GetWindowRect(tray, out)) {
    // Prefer the left side (chevron/app icon area) of TrayNotifyWnd.
    if (out->right - out->left > 64) {
      out->right = out->left + 48;
    }
    return true;
  }
  RECT tb{};
  if (GetWindowRect(taskbar, &tb)) {
    out->left = tb.right - 88;
    out->right = tb.right - 48;
    out->top = tb.top;
    out->bottom = tb.bottom;
    return true;
  }
  return false;
}

bool ContainsCaseInsensitive(const std::wstring& hay, const std::wstring& needle) {
  if (needle.empty()) return false;
  auto lower = [](wchar_t c) {
    return (c >= L'A' && c <= L'Z') ? static_cast<wchar_t>(c + (L'a' - L'A')) : c;
  };
  for (size_t i = 0; i + needle.size() <= hay.size(); ++i) {
    bool match = true;
    for (size_t j = 0; j < needle.size(); ++j) {
      if (lower(hay[i + j]) != lower(needle[j])) {
        match = false;
        break;
      }
    }
    if (match) return true;
  }
  return false;
}

HWND FindTaskbarOnMonitor(HMONITOR target_monitor) {
  if (!target_monitor) return FindWindowW(L"Shell_TrayWnd", nullptr);

  HWND primary = FindWindowW(L"Shell_TrayWnd", nullptr);
  if (primary &&
      MonitorFromWindow(primary, MONITOR_DEFAULTTONEAREST) == target_monitor) {
    return primary;
  }

  HWND found = nullptr;
  HWND secondary = nullptr;
  while ((secondary = FindWindowExW(nullptr, secondary,
                                    L"Shell_SecondaryTrayWnd", nullptr)) !=
         nullptr) {
    if (MonitorFromWindow(secondary, MONITOR_DEFAULTTONEAREST) ==
        target_monitor) {
      found = secondary;
      break;
    }
  }
  return found ? found : primary;
}

bool FindTaskbarButtonRect(HWND target_hwnd,
                           HMONITOR preferred_monitor,
                           RECT* out) {
  HWND taskbar = FindTaskbarOnMonitor(preferred_monitor);
  if (!taskbar) return false;

  // Locate TrayNotifyWnd on primary taskbar so we strictly exclude tray icons.
  RECT tray_rc{};
  HWND tray = FindWindowExW(taskbar, nullptr, L"TrayNotifyWnd", nullptr);
  const bool has_tray = (tray != nullptr && GetWindowRect(tray, &tray_rc));
  const int max_x = has_tray ? tray_rc.left : (1 << 30);

  wchar_t title[256] = {0};
  GetWindowTextW(target_hwnd, title, 256);
  std::wstring needle = (title[0] != L'\0') ? title : L"Nier";

  HRESULT hr_init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool need_uninit = SUCCEEDED(hr_init);

  IUIAutomation* uia = nullptr;
  bool found = false;
  if (SUCCEEDED(CoCreateInstance(CLSID_CUIAutomation, nullptr,
                                 CLSCTX_INPROC_SERVER, IID_IUIAutomation,
                                 reinterpret_cast<void**>(&uia))) &&
      uia != nullptr) {
    IUIAutomationElement* root = nullptr;
    if (SUCCEEDED(uia->ElementFromHandle(taskbar, &root)) && root != nullptr) {
      VARIANT var_type{};
      var_type.vt = VT_I4;
      var_type.lVal = UIA_ButtonControlTypeId;
      IUIAutomationCondition* cond = nullptr;
      if (SUCCEEDED(uia->CreatePropertyCondition(UIA_ControlTypePropertyId,
                                                 var_type, &cond)) &&
          cond != nullptr) {
        IUIAutomationElementArray* buttons = nullptr;
        if (SUCCEEDED(root->FindAll(TreeScope_Descendants, cond, &buttons)) &&
            buttons != nullptr) {
          int count = 0;
          buttons->get_Length(&count);
          for (int i = 0; i < count; ++i) {
            IUIAutomationElement* btn = nullptr;
            if (FAILED(buttons->GetElement(i, &btn)) || !btn) continue;
            RECT rc{};
            if (SUCCEEDED(btn->get_CurrentBoundingRectangle(&rc)) &&
                (rc.right - rc.left) >= 24 && (rc.bottom - rc.top) >= 24 &&
                rc.right <= max_x) {
              BSTR bstr_name = nullptr;
              if (SUCCEEDED(btn->get_CurrentName(&bstr_name)) && bstr_name) {
                std::wstring name(bstr_name);
                SysFreeString(bstr_name);
                if (ContainsCaseInsensitive(name, needle) ||
                    ContainsCaseInsensitive(name, L"nier")) {
                  *out = rc;
                  found = true;
                  btn->Release();
                  break;
                }
              }
            }
            btn->Release();
          }
          buttons->Release();
        }
        cond->Release();
      }
      root->Release();
    }
    uia->Release();
  }

  if (need_uninit) CoUninitialize();

  // If UIA couldn't match the button on this monitor's taskbar, fall back to
  // the center of THAT monitor's taskbar (never jump to the primary monitor).
  if (!found) {
    RECT tb{};
    if (GetWindowRect(taskbar, &tb)) {
      const int cx = (tb.left + tb.right) / 2;
      out->left = cx - 24;
      out->right = cx + 24;
      out->top = tb.top;
      out->bottom = tb.bottom;
      found = true;
    }
  }

  if (found) {
    g_last_taskbar_rect = *out;
    g_has_last_taskbar_rect = true;
  }
  return found;
}

RECT GetWorkAreaForWindow(HWND hwnd) {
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

void StartGenieMinimize(HWND hwnd) {
  RECT cur{};
  if (!GetWindowRect(hwnd, &cur)) {
    ShowWindow(hwnd, SW_MINIMIZE);
    return;
  }
  RECT anchor{};
  const RECT* anchor_ptr = nullptr;
  HMONITOR target_mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  if (g_anim_follow_cursor) {
    POINT pt{};
    if (GetCursorPos(&pt)) {
      target_mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    }
  }
  if (FindTaskbarButtonRect(hwnd, target_mon, &anchor)) {
    anchor_ptr = &anchor;
  } else if (g_has_last_taskbar_rect) {
    anchor_ptr = &g_last_taskbar_rect;
  }

  g_was_minimized = true;
  g_suppress_restore_anim = true;
  // Keep HWND visible in taskbar at alpha=0 so the button NEVER moves to the right.
  const bool started = g_genie.Start(
      hwnd, GenieMode::kMinimizeToTaskbar, cur, cur, anchor_ptr, [hwnd]() {
        ShowWindow(hwnd, SW_MINIMIZE);
        SetWindowOpacity(hwnd, 255);
        g_suppress_restore_anim = false;
      });
  if (started) {
    SetWindowOpacity(hwnd, 0);
  } else {
    g_suppress_restore_anim = false;
  }
}

void StartGenieHideToTray(HWND hwnd) {
  RECT cur{};
  if (!GetWindowRect(hwnd, &cur)) {
    g_was_hidden_to_tray = true;
    ShowWindow(hwnd, SW_HIDE);
    return;
  }
  RECT anchor{};
  const RECT* anchor_ptr = FindTrayRect(&anchor) ? &anchor : nullptr;

  g_suppress_restore_anim = true;
  const bool started = g_genie.Start(
      hwnd, GenieMode::kCloseToTray, cur, cur, anchor_ptr, [hwnd]() {
        g_was_hidden_to_tray = true;
        ShowWindow(hwnd, SW_HIDE);
        SetWindowOpacity(hwnd, 255);
        SetProcessWorkingSetSize(GetCurrentProcess(),
                                 static_cast<SIZE_T>(-1),
                                 static_cast<SIZE_T>(-1));
        g_suppress_restore_anim = false;
      });
  if (started) {
    SetWindowOpacity(hwnd, 0);
  } else {
    g_suppress_restore_anim = false;
  }
}

void StartGenieCrtQuit(HWND hwnd) {
  SaveWindowBounds(hwnd);
  RECT cur{};
  if (!GetWindowRect(hwnd, &cur)) {
    DestroyWindow(hwnd);
    return;
  }
  g_suppress_restore_anim = true;
  const bool started = g_genie.Start(
      hwnd, GenieMode::kCrtOff, cur, cur, nullptr, [hwnd]() {
        SetWindowOpacity(hwnd, 255);
        DestroyWindow(hwnd);
      });
  if (started) {
    SetWindowOpacity(hwnd, 0);
  } else {
    DestroyWindow(hwnd);
  }
}

void StartGenieToggleMaximize(HWND hwnd) {
  RECT cur{};
  if (!GetWindowRect(hwnd, &cur)) return;
  const bool want_restore = g_anim_is_maximized || IsZoomed(hwnd);
  RECT target{};
  if (want_restore) {
    if (g_has_saved_normal_rect) {
      target = g_saved_normal_rect;
    } else {
      WINDOWPLACEMENT wp{};
      wp.length = sizeof(WINDOWPLACEMENT);
      GetWindowPlacement(hwnd, &wp);
      target = wp.rcNormalPosition;
    }
  } else {
    g_saved_normal_rect = cur;
    g_has_saved_normal_rect = true;
    target = GetWorkAreaForWindow(hwnd);
  }

  g_suppress_restore_anim = true;
  const bool started = g_genie.Start(
      hwnd, want_restore ? GenieMode::kUnmaximize : GenieMode::kMaximize, cur,
      target, nullptr, [hwnd, want_restore]() {
        g_anim_is_maximized = !want_restore;
        ApplyWindowCornerRegion(hwnd);
        // Wait for DWM to composite the pre-resized frame at alpha=0, then
        // reveal BEFORE the overlay window is destroyed -> zero flicker and
        // no redundant second layout pass!
        DwmFlush();
        SetWindowOpacity(hwnd, 255);
        SetForegroundWindow(hwnd);
        g_suppress_restore_anim = false;
      });
  if (started) {
    SetWindowOpacity(hwnd, 0);
    // Resize ONCE while invisible so Flutter finishes layout during the
    // fast Accordion overlay animation instead of stuttering at the end.
    SetWindowPos(hwnd, nullptr, target.left, target.top,
                 target.right - target.left, target.bottom - target.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  } else {
    g_suppress_restore_anim = false;
  }
}

void StartGenieRestore(HWND hwnd, GenieMode mode) {
  RECT cur{};
  if (!GetWindowRect(hwnd, &cur)) {
    ShowWindow(hwnd, SW_SHOW);
    SetWindowOpacity(hwnd, 255);
    return;
  }
  RECT anchor{};
  const RECT* anchor_ptr = nullptr;
  if (mode == GenieMode::kRestoreFromTray) {
    if (FindTrayRect(&anchor)) {
      POINT pt{};
      // If user clicked directly on the tray area, anchor to that exact icon X!
      if (GetCursorPos(&pt) && pt.y >= anchor.top - 24 &&
          pt.y <= anchor.bottom + 24 && pt.x >= anchor.left - 80 &&
          pt.x <= anchor.right + 120) {
        anchor.left = pt.x - 16;
        anchor.right = pt.x + 16;
      }
      anchor_ptr = &anchor;
    }
  } else {
    HMONITOR target_mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    if (g_anim_follow_cursor) {
      POINT pt{};
      if (GetCursorPos(&pt)) {
        target_mon = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
      }
    }
    if (FindTaskbarButtonRect(hwnd, target_mon, &anchor)) {
      anchor_ptr = &anchor;
    } else if (g_has_last_taskbar_rect) {
      anchor_ptr = &g_last_taskbar_rect;
    }
  }

  g_suppress_restore_anim = true;
  SetWindowOpacity(hwnd, 0);
  if (mode == GenieMode::kRestoreFromTray) {
    ShowWindow(hwnd, SW_SHOW);
  } else {
    ShowWindow(hwnd, SW_RESTORE);
  }
  const bool started = g_genie.Start(hwnd, mode, cur, cur, anchor_ptr, [hwnd]() {
    DwmFlush();
    SetWindowOpacity(hwnd, 255);
    SetForegroundWindow(hwnd);
    ApplyWindowCornerRegion(hwnd);
    g_suppress_restore_anim = false;
  });
  if (!started) {
    SetWindowOpacity(hwnd, 255);
    SetForegroundWindow(hwnd);
    g_suppress_restore_anim = false;
  }
}

void ApplyWindowCornerRegion(HWND hwnd) {
  if (!g_custom_title_bar || IsZoomed(hwnd) || g_anim_is_maximized ||
      (g_corner_tl <= 0 && g_corner_tr <= 0 && g_corner_bl <= 0 &&
       g_corner_br <= 0)) {
    SetWindowRgn(hwnd, nullptr, TRUE);
    return;
  }
  RECT rc{};
  GetWindowRect(hwnd, &rc);
  const int w = rc.right - rc.left;
  const int h = rc.bottom - rc.top;
  if (w <= 0 || h <= 0) return;

  const UINT dpi = GetDpiForWindow(hwnd);
  const int scale = static_cast<int>(dpi == 0 ? 96 : dpi);
  auto scaled = [&](int logical) {
    int r = MulDiv(logical, scale, 96);
    const int max_r = (w < h ? w : h) / 2;
    if (r < 0) r = 0;
    if (r > max_r) r = max_r;
    return r;
  };
  const int tl = scaled(g_corner_tl);
  const int tr = scaled(g_corner_tr);
  const int bl = scaled(g_corner_bl);
  const int br = scaled(g_corner_br);

  HRGN rgn = CreateRectRgn(0, 0, w + 1, h + 1);
  auto carveCorner = [&](int cx, int cy, int r, int rx0, int ry0, int rx1,
                         int ry1) {
    if (r <= 0) return;
    HRGN box = CreateRectRgn(rx0, ry0, rx1, ry1);
    HRGN ellipse =
        CreateEllipticRgn(cx - r, cy - r, cx + r + 1, cy + r + 1);
    HRGN cut = CreateRectRgn(0, 0, 0, 0);
    CombineRgn(cut, box, ellipse, RGN_DIFF);
    CombineRgn(rgn, rgn, cut, RGN_DIFF);
    DeleteObject(box);
    DeleteObject(ellipse);
    DeleteObject(cut);
  };
  carveCorner(tl, tl, tl, 0, 0, tl, tl);
  carveCorner(w - tr, tr, tr, w - tr, 0, w + 1, tr);
  carveCorner(bl, h - bl, bl, 0, h - bl, bl, h + 1);
  carveCorner(w - br, h - br, br, w - br, h - br, w + 1, h + 1);
  SetWindowRgn(hwnd, rgn, TRUE);
}

void CleanupWindowsCore() {
  wchar_t exe_path[MAX_PATH] = {0};
  if (GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) {
    return;
  }
  std::wstring exe_dir(exe_path);
  const size_t slash = exe_dir.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return;
  }
  exe_dir.erase(slash);
  const std::wstring dir = exe_dir + L"\\data\\core-win\\";
  const std::wstring pid_path = dir + L"mihomo.pid";
  std::wifstream pid_file(pid_path);
  int pid = 0;
  if (pid_file >> pid && pid > 0) {
    HANDLE process = OpenProcess(
        PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (process != nullptr) {
      wchar_t image_path[MAX_PATH] = {0};
      DWORD size = MAX_PATH;
      if (QueryFullProcessImageNameW(process, 0, image_path, &size) &&
          wcsstr(image_path, L"mihomo.exe") != nullptr) {
        TerminateProcess(process, 0);
      }
      CloseHandle(process);
    }
  }
  const std::wstring restore_path = dir + L"restore_proxy.reg";
  if (GetFileAttributesW(restore_path.c_str()) != INVALID_FILE_ATTRIBUTES) {
    const std::wstring command =
        L"reg import \"" + restore_path + L"\" >nul 2>&1";
    _wsystem(command.c_str());
  }
  DeleteFileW(pid_path.c_str());
  DeleteFileW(restore_path.c_str());
  DeleteFileW((dir + L"system_proxy_backup.json").c_str());
}
}  // namespace
FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Custom channel for native Windows title bar theme & frameless toggle.
  static auto window_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "nier/window",
          &flutter::StandardMethodCodec::GetInstance());
  g_window_channel = window_channel.get();
  HWND hwnd = GetHandle();
  DragAcceptFiles(hwnd, TRUE);
  ChangeWindowMessageFilterEx(hwnd, WM_DROPFILES, MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(hwnd, 0x0049 /* WM_COPYGLOBALDATA */,
                              MSGFLT_ALLOW, nullptr);
  ChangeWindowMessageFilterEx(hwnd, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
  window_channel->SetMethodCallHandler(
      [hwnd](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "setDarkTitleBar") {
          const auto* args = std::get_if<bool>(call.arguments());
          BOOL dark = (args != nullptr && *args) ? TRUE : FALSE;
          DwmSetWindowAttribute(hwnd, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */,
                                &dark, sizeof(dark));
          result->Success();
          return;
        }
        if (method == "setCustomTitleBar") {
          const auto* args = std::get_if<bool>(call.arguments());
          const bool custom = (args != nullptr && *args);
          g_custom_title_bar = custom;
          LONG_PTR style = GetWindowLongPtr(hwnd, GWL_STYLE);
          if (custom) {
            style &= ~WS_CAPTION;
            style |= WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU;
          } else {
            style |= WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU;
          }
          SetWindowLongPtr(hwnd, GWL_STYLE, style);
          SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                       SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                           SWP_FRAMECHANGED);
          ApplyWindowCornerRegion(hwnd);
          result->Success();
          return;
        }
        if (method == "setWindowAnimFollowCursor") {
          const auto* args = std::get_if<bool>(call.arguments());
          g_anim_follow_cursor = (args != nullptr && *args);
          result->Success();
          return;
        }
        if (method == "setWindowCornerRadii") {
          const auto* list =
              std::get_if<flutter::EncodableList>(call.arguments());
          if (list != nullptr && list->size() == 4) {
            auto readInt = [&](size_t i) {
              if (const auto* d = std::get_if<double>(&(*list)[i])) {
                return static_cast<int>(*d + 0.5);
              }
              if (const auto* v = std::get_if<int>(&(*list)[i])) return *v;
              return 0;
            };
            g_corner_tl = readInt(0);
            g_corner_tr = readInt(1);
            g_corner_bl = readInt(2);
            g_corner_br = readInt(3);
            ApplyWindowCornerRegion(hwnd);
          }
          result->Success();
          return;
        }
        if (method == "startResize") {
          const auto* edge = std::get_if<int>(call.arguments());
          if (edge != nullptr) {
            ReleaseCapture();
            SendMessage(hwnd, WM_NCLBUTTONDOWN, static_cast<WPARAM>(*edge), 0);
          }
          result->Success();
          return;
        }
        if (method == "startDrag") {
          ReleaseCapture();
          SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
          return;
        }
        if (method == "minimize") {
          if (g_custom_title_bar && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
            StartGenieMinimize(hwnd);
          } else {
            ShowWindow(hwnd, SW_MINIMIZE);
          }
          result->Success();
          return;
        }
        if (method == "toggleMaximize") {
          if (g_custom_title_bar && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
            StartGenieToggleMaximize(hwnd);
          } else {
            WINDOWPLACEMENT wp{};
            wp.length = sizeof(WINDOWPLACEMENT);
            GetWindowPlacement(hwnd, &wp);
            ShowWindow(hwnd, wp.showCmd == SW_SHOWMAXIMIZED ? SW_RESTORE
                                                            : SW_MAXIMIZE);
          }
          result->Success();
          return;
        }
        if (method == "close") {
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
          return;
        }
        if (method == "trimMemory") {
          SetProcessWorkingSetSize(GetCurrentProcess(),
                                   static_cast<SIZE_T>(-1),
                                   static_cast<SIZE_T>(-1));
          result->Success();
          return;
        }
        if (method == "setHideOnClose") {
          const auto* args = std::get_if<bool>(call.arguments());
          g_hide_on_close = (args != nullptr && *args);
          result->Success();
          return;
        }
        if (method == "hideToTray") {
          if (g_custom_title_bar && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
            StartGenieHideToTray(hwnd);
          } else {
            g_was_hidden_to_tray = true;
            ShowWindow(hwnd, SW_HIDE);
            SetProcessWorkingSetSize(GetCurrentProcess(),
                                     static_cast<SIZE_T>(-1),
                                     static_cast<SIZE_T>(-1));
          }
          result->Success();
          return;
        }
        if (method == "restoreFromTray") {
          if (g_genie.IsAnimating()) {
            result->Success();
            return;
          }
          // Already visible on screen: just bring to front, do NOT replay restore animation.
          if (IsWindowVisible(hwnd) && !IsIconic(hwnd) &&
              !g_was_hidden_to_tray && !g_was_minimized) {
            SetForegroundWindow(hwnd);
            result->Success();
            return;
          }
          if (g_custom_title_bar) {
            // Explicitly invoked from the tray icon: ALWAYS animate from the tray,
            // even if the window was previously minimized to the taskbar.
            g_was_hidden_to_tray = false;
            g_was_minimized = false;
            StartGenieRestore(hwnd, GenieMode::kRestoreFromTray);
          } else {
            if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
            ShowWindow(hwnd, SW_SHOW);
            SetForegroundWindow(hwnd);
          }
          result->Success();
          return;
        }
        if (method == "forceQuit") {
          g_force_quit = true;
          if (g_custom_title_bar && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
            StartGenieCrtQuit(hwnd);
          } else {
            PostMessage(hwnd, WM_CLOSE, 0, 0);
          }
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    RestoreWindowBounds(GetHandle());
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  KillTimer(GetHandle(), kResizeDebounceTimerId);
  DragAcceptFiles(GetHandle(), FALSE);
  g_window_channel = nullptr;
  SaveWindowBounds(GetHandle());
  g_genie.Cancel();
  CleanupWindowsCore();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_DROPFILES) {
    HDROP hdrop = reinterpret_cast<HDROP>(wparam);
    const UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
    flutter::EncodableList paths;
    paths.reserve(count);
    for (UINT i = 0; i < count; ++i) {
      const UINT len = DragQueryFileW(hdrop, i, nullptr, 0);
      if (len == 0) continue;
      std::wstring wpath(len + 1, L'\0');
      DragQueryFileW(hdrop, i, wpath.data(), len + 1);
      wpath.resize(len);
      const int utf8_len = WideCharToMultiByte(
          CP_UTF8, 0, wpath.c_str(), static_cast<int>(wpath.size()), nullptr, 0,
          nullptr, nullptr);
      if (utf8_len > 0) {
        std::string utf8(utf8_len, '\0');
        WideCharToMultiByte(CP_UTF8, 0, wpath.c_str(),
                            static_cast<int>(wpath.size()), utf8.data(),
                            utf8_len, nullptr, nullptr);
        paths.emplace_back(std::move(utf8));
      }
    }
    DragFinish(hdrop);
    if (!paths.empty() && g_window_channel != nullptr) {
      g_window_channel->InvokeMethod(
          "onFilesDropped",
          std::make_unique<flutter::EncodableValue>(std::move(paths)));
    }
    return 0;
  }

  // Intercept taskbar button minimize / restore / maximize clicks so they
  // also play the real Genie animation toward/from the taskbar button.
  if (message == WM_SYSCOMMAND && g_custom_title_bar && !g_genie.IsAnimating() &&
      !g_suppress_restore_anim) {
    const WPARAM cmd = wparam & 0xFFF0;
    if (cmd == SC_MINIMIZE && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
      StartGenieMinimize(hwnd);
      return 0;
    }
    if (cmd == SC_RESTORE && (IsIconic(hwnd) || g_was_minimized)) {
      g_was_minimized = false;
      StartGenieRestore(hwnd, GenieMode::kRestoreFromTaskbar);
      return 0;
    }
    if (cmd == SC_MAXIMIZE && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
      StartGenieToggleMaximize(hwnd);
      return 0;
    }
  }

  // Play Genie restore animation when returning from taskbar or tray.
  if (message == WM_SHOWWINDOW && wparam == TRUE && g_custom_title_bar &&
      !g_suppress_restore_anim && !g_genie.IsAnimating()) {
    if (g_was_hidden_to_tray) {
      g_was_hidden_to_tray = false;
      StartGenieRestore(hwnd, GenieMode::kRestoreFromTray);
      return 0;
    }
    if (g_was_minimized) {
      g_was_minimized = false;
      StartGenieRestore(hwnd, GenieMode::kRestoreFromTaskbar);
      return 0;
    }
  }

  // When「关闭窗口时后台运行」is enabled, intercept WM_CLOSE natively so
  // clicking X / Alt+F4 / taskbar close never destroys the process.
  if (message == WM_CLOSE && g_hide_on_close && !g_force_quit) {
    if (g_custom_title_bar && IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
      StartGenieHideToTray(hwnd);
    } else {
      g_was_hidden_to_tray = true;
      ShowWindow(hwnd, SW_HIDE);
      SetProcessWorkingSetSize(GetCurrentProcess(),
                               static_cast<SIZE_T>(-1),
                               static_cast<SIZE_T>(-1));
    }
    return 0;
  }

  if (message == WM_CLOSE && g_custom_title_bar && IsWindowVisible(hwnd) &&
      !IsIconic(hwnd) && !g_genie.IsAnimating()) {
    StartGenieCrtQuit(hwnd);
    return 0;
  }

  // Remove non-client top border seam when using custom Flutter title bar.
  if (message == WM_NCCALCSIZE && g_custom_title_bar && wparam == TRUE) {
    return 0;
  }

  // The custom title bar is painted entirely by Flutter in the client area.
  // When Windows changes activation, its default non-client handling would
  // still paint the native caption/frame for one frame. Suppress only those
  // default paint paths in custom mode, while permitting the activation
  // change itself to complete. Native title-bar mode and the window animation
  // messages below are deliberately left untouched.
  if (g_custom_title_bar) {
    if (message == WM_NCACTIVATE) {
      return TRUE;
    }
    if (message == WM_NCPAINT || message == kMsgNcUahDrawCaption ||
        message == kMsgNcUahDrawFrame) {
      return 0;
    }
  }

  // Prevent Windows from showing ghost native caption buttons on top-right.
  if (message == WM_NCHITTEST && g_custom_title_bar) {
    return HTCLIENT;
  }

  // Enforce a minimum logical window size (DPI scaled), and clamp maximized
  // bounds to the monitor work area so custom title bar never covers taskbar.
  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    const UINT dpi = GetDpiForWindow(hwnd);
    info->ptMinTrackSize.x = MulDiv(400, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
    info->ptMinTrackSize.y = MulDiv(500, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
    if (g_custom_title_bar) {
      HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
      MONITORINFO mi{};
      mi.cbSize = sizeof(MONITORINFO);
      if (GetMonitorInfo(monitor, &mi)) {
        info->ptMaxPosition.x = mi.rcWork.left - mi.rcMonitor.left;
        info->ptMaxPosition.y = mi.rcWork.top - mi.rcMonitor.top;
        info->ptMaxSize.x = mi.rcWork.right - mi.rcWork.left;
        info->ptMaxSize.y = mi.rcWork.bottom - mi.rcWork.top;
      }
    }
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_SIZE:
      if (!g_genie.IsAnimating()) {
        // Debounce expensive HRGN corner region rebuilds while dragging borders.
        SetTimer(hwnd, kResizeDebounceTimerId, kResizeDebounceMs, nullptr);
      }
      break;
    case WM_EXITSIZEMOVE:
      KillTimer(hwnd, kResizeDebounceTimerId);
      ApplyWindowCornerRegion(hwnd);
      if (!g_anim_is_maximized && !IsZoomed(hwnd) && !IsIconic(hwnd)) {
        SaveWindowBounds(hwnd);
      }
      break;
    case WM_TIMER:
      if (wparam == kResizeDebounceTimerId) {
        KillTimer(hwnd, kResizeDebounceTimerId);
        if (!g_genie.IsAnimating()) {
          ApplyWindowCornerRegion(hwnd);
        }
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
