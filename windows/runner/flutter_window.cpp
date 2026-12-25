#include "flutter_window.h"

#include <dwmapi.h>
#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#pragma comment(lib, "dwmapi.lib")

#include <cstdlib>
#include <fstream>
#include <string>

namespace {
bool g_custom_title_bar = false;
bool g_hide_on_close = false;
bool g_force_quit = false;
int g_corner_tl = 0;
int g_corner_tr = 0;
int g_corner_bl = 0;
int g_corner_br = 0;

void ApplyWindowCornerRegion(HWND hwnd) {
  if (!g_custom_title_bar || IsZoomed(hwnd) ||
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
  HWND hwnd = GetHandle();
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
          ShowWindow(hwnd, SW_MINIMIZE);
          result->Success();
          return;
        }
        if (method == "toggleMaximize") {
          WINDOWPLACEMENT wp{};
          wp.length = sizeof(WINDOWPLACEMENT);
          GetWindowPlacement(hwnd, &wp);
          ShowWindow(hwnd, wp.showCmd == SW_SHOWMAXIMIZED ? SW_RESTORE
                                                          : SW_MAXIMIZE);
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
        if (method == "forceQuit") {
          g_force_quit = true;
          PostMessage(hwnd, WM_CLOSE, 0, 0);
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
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
  // When「关闭窗口时后台运行」is enabled, intercept WM_CLOSE natively so
  // clicking X / Alt+F4 / taskbar close never destroys the process.
  if (message == WM_CLOSE && g_hide_on_close && !g_force_quit) {
    ShowWindow(hwnd, SW_HIDE);
    SetProcessWorkingSetSize(GetCurrentProcess(),
                             static_cast<SIZE_T>(-1),
                             static_cast<SIZE_T>(-1));
    return 0;
  }

  // Remove non-client top border seam when using custom Flutter title bar.
  if (message == WM_NCCALCSIZE && g_custom_title_bar && wparam == TRUE) {
    return 0;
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
      ApplyWindowCornerRegion(hwnd);
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
