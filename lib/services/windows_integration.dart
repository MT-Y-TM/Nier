import 'dart:async';
import 'dart:io';

import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/models.dart';
import '../providers.dart';
import 'health_check_controller.dart';
import 'single_instance.dart';

/// Windows 后台运行相关设置。
class WindowsIntegrationSettings {
  const WindowsIntegrationSettings({
    this.background = true,
    this.tray = true,
    this.startup = false,
  });

  /// 关闭窗口时隐藏到托盘后台，而不是退出应用。
  final bool background;

  /// 显示系统托盘图标。
  final bool tray;

  /// 登录 Windows 后自动启动。
  final bool startup;

  WindowsIntegrationSettings copyWith({
    bool? background,
    bool? tray,
    bool? startup,
  }) {
    return WindowsIntegrationSettings(
      background: background ?? this.background,
      tray: tray ?? this.tray,
      startup: startup ?? this.startup,
    );
  }
}

/// 管理 Windows 窗口关闭行为、托盘图标和开机启动。
///
/// 只在 Windows 上执行原生操作；其它平台保持空实现，避免影响 Android。
class WindowsIntegrationController
    extends StateNotifier<WindowsIntegrationSettings> {
  WindowsIntegrationController({
    this.launchedByAutostart = false,
    this.onSetMode,
    this.onQuickTest,
    this.onToggleConnect,
    this.readMode,
    this.readRunning,
    this.readCurrentProfileName,
  }) : super(const WindowsIntegrationSettings());

  /// 本次是否由开机启动项带着 --autostart 参数启动。
  final bool launchedByAutostart;

  final Future<void> Function(ProxyMode mode)? onSetMode;
  final Future<void> Function()? onQuickTest;
  final Future<void> Function()? onToggleConnect;
  final ProxyMode Function()? readMode;
  final bool Function()? readRunning;
  final String? Function()? readCurrentProfileName;

  static const _backgroundKey = 'nier.windows.background';
  static const _trayKey = 'nier.windows.tray';
  static const _startupKey = 'nier.windows.startup';

  Window? _window;
  TrayIcon? _trayIcon;
  Menu? _trayMenu;
  LaunchAtLogin? _launchAtLogin;
  bool _ready = false;
  bool _quitting = false;
  bool _userRequestedShow = false;

  bool get ready => _ready;

  Future<void> _loadAndApply() async {
    if (!Platform.isWindows) return;

    final prefs = await SharedPreferences.getInstance();
    var loaded = WindowsIntegrationSettings(
      background: prefs.getBool(_backgroundKey) ?? true,
      tray: prefs.getBool(_trayKey) ?? true,
      startup: prefs.getBool(_startupKey) ?? false,
    );
    if (loaded.background && !loaded.tray) {
      loaded = loaded.copyWith(tray: true);
    }
    if (!mounted) return;
    state = loaded;

    _window = await _currentWindow();
    _window?.addListener(_onWindowEvent);
    SingleInstanceGuard.onActivate = () => unawaited(_showWindow());

    if (state.tray) {
      try {
        await _showTray();
      } catch (error) {
        debugPrint('[WindowsIntegration] tray unavailable: $error');
        // 没有可用托盘时不能把窗口藏起来，否则用户无法恢复窗口。
        state = state.copyWith(background: false, tray: false);
        await _persist();
      }
    }

    await _initStartup(prefs);

    _ready = true;
    if (mounted) state = state.copyWith();
  }

  /// 首帧绘制后再隐藏开机启动窗口。
  ///
  /// Flutter Windows runner/engine 在首帧后仍可能把窗口显示一次，因此
  /// 隐藏后短暂检查，确认没有再次被系统/runner 显示。
  Future<void> applyAutostartVisibility() async {
    for (var i = 0; i < 50 && !_ready; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!launchedByAutostart || !state.background || _trayIcon == null) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await _hideWindow();
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!mounted || _userRequestedShow || !state.background) return;
      if (_window?.isVisible ?? false) await _hideWindow();
    }
  }

  Future<Window?> _currentWindow() async {
    for (var i = 0; i < 30; i++) {
      final window = WindowManager.instance.getCurrent();
      if (window != null) return window;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  void _onWindowEvent(WindowEvent event) {
    if (event is! WindowCloseRequestedEvent) return;
    if (_quitting) return;
    if (!state.background || _trayIcon == null) return;

    // 主动取消关闭请求，再把窗口隐藏到后台；内核、VPN 与定时任务继续运行。
    event.request.cancel();
    unawaited(_hideWindow());
  }

  Future<void> _hideWindow() async {
    final window = _window;
    if (window == null) return;
    window.hide();
  }

  Future<void> _showWindow() async {
    final window = _window;
    if (window == null) return;
    _userRequestedShow = true;
    if (window.isMinimized) window.restore();
    window.show();
    window.focus();
  }

  Future<void> _initStartup(SharedPreferences prefs) async {
    if (!LaunchAtLogin.isSupported()) return;
    final launcher = LaunchAtLogin.createWithIdAndDisplayName('Nier', 'Nier');
    if (launcher == null) return;
    _launchAtLogin = launcher;
    launcher.setProgram(Platform.resolvedExecutable, const ['--autostart']);
    final actual = launcher.isEnabled;
    if (actual != prefs.getBool(_startupKey)) {
      state = state.copyWith(startup: actual);
      await _persist();
    } else if (state.startup != actual) {
      state = state.copyWith(startup: actual);
    }
  }

  Future<void> _showTray() async {
    if (_trayIcon != null) return;
    final icon = TrayIcon.create();
    if (icon == null) {
      throw StateError('无法创建系统托盘图标');
    }
    try {
      icon.icon = ImageAsset.fromAsset('assests/tray_icon.ico');
      icon.setTooltip('Nier');
      icon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
      icon.addListener((event) {
        if (event is TrayIconClickedEvent ||
            event is TrayIconDoubleClickedEvent) {
          unawaited(_showWindow());
        }
      });
      _trayIcon = icon;
      rebuildTrayMenu();
      if (!icon.setVisible(true)) {
        _trayIcon = null;
        throw StateError('系统托盘图标无法显示');
      }
    } catch (error) {
      icon.dispose();
      rethrow;
    }
  }

  /// 按当前代理模式、运行状态与配置名称重建托盘右键菜单。
  void rebuildTrayMenu() {
    final icon = _trayIcon;
    if (icon == null) return;
    final menu = Menu.create();
    if (menu == null) return;

    MenuItem? addAction(String label, VoidCallback onClick) {
      final item = MenuItem.createWithLabelAndType(label, MenuItemType.normal);
      if (item == null) return null;
      item.addListener((event) {
        if (event is MenuItemClickedEvent) onClick();
      });
      menu.addItem(item);
      return item;
    }

    addAction('显示 Nier', () => unawaited(_showWindow()));
    menu.addSeparator();

    final currentMode = readMode?.call() ?? ProxyMode.rule;
    for (final mode in ProxyMode.values) {
      final prefix = mode == currentMode ? '✓ ' : '   ';
      addAction('$prefix${mode.label}模式', () {
        final handler = onSetMode;
        if (handler != null) {
          unawaited(handler(mode).then((_) => rebuildTrayMenu()));
        }
      });
    }

    menu.addSeparator();

    final running = readRunning?.call() ?? false;
    final profileName = readCurrentProfileName?.call();
    final connectLabel = running
        ? '断开连接${profileName != null ? '（$profileName）' : ''}'
        : '连接${profileName != null ? '（$profileName）' : ''}';
    addAction(connectLabel, () {
      final handler = onToggleConnect;
      if (handler != null) {
        unawaited(handler().then((_) => rebuildTrayMenu()));
      }
    });
    addAction('快速测速', () {
      final handler = onQuickTest;
      if (handler != null) unawaited(handler());
    });

    menu.addSeparator();
    addAction('退出 Nier', () => unawaited(_quit()));

    final previousMenu = _trayMenu;
    icon.setContextMenu(menu);
    _trayMenu = menu;
    previousMenu?.dispose();
  }

  Future<void> _hideTray() async {
    final icon = _trayIcon;
    final menu = _trayMenu;
    _trayIcon = null;
    _trayMenu = null;
    if (icon != null) {
      icon.setVisible(false);
      icon.dispose();
    }
    menu?.dispose();
  }

  Future<void> _quit() async {
    _quitting = true;
    final icon = _trayIcon;
    final menu = _trayMenu;
    _trayIcon = null;
    _trayMenu = null;
    if (icon != null) {
      icon.setVisible(false);
      icon.dispose();
    }
    menu?.dispose();
    unawaited(SingleInstanceGuard.dispose());
    _window?.close();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_backgroundKey, state.background);
      await prefs.setBool(_trayKey, state.tray);
      await prefs.setBool(_startupKey, state.startup);
    } catch (_) {
      // 持久化失败不影响本次运行行为
    }
  }

  /// 开启后关闭窗口将隐藏到后台；同时确保托盘图标可用。
  Future<String?> setBackground(bool enabled) async {
    if (!Platform.isWindows) return null;
    try {
      if (enabled) {
        await _showTray();
        state = state.copyWith(background: true, tray: true);
      } else {
        state = state.copyWith(background: false);
      }
      await _persist();
      return null;
    } catch (error) {
      return '后台运行设置失败：$error';
    }
  }

  /// 托盘图标是隐藏窗口后恢复界面的入口；关闭托盘会同时关闭后台运行。
  Future<String?> setTray(bool enabled) async {
    if (!Platform.isWindows) return null;
    try {
      if (enabled) {
        await _showTray();
        state = state.copyWith(tray: true);
      } else {
        state = state.copyWith(tray: false, background: false);
        await _hideTray();
      }
      await _persist();
      return null;
    } catch (error) {
      return '托盘图标设置失败：$error';
    }
  }

  Future<String?> setStartup(bool enabled) async {
    if (!Platform.isWindows) return null;
    final launcher = _launchAtLogin;
    if (launcher == null) return '当前系统不支持开机自启动';
    try {
      launcher.setProgram(Platform.resolvedExecutable, const ['--autostart']);
      final ok = enabled ? launcher.enable() : launcher.disable();
      if (!ok) return '开机自启动设置失败';
      state = state.copyWith(startup: launcher.isEnabled);
      await _persist();
      return null;
    } catch (error) {
      return '开机自启动设置失败：$error';
    }
  }

  @override
  void dispose() {
    _trayIcon?.setVisible(false);
    _trayIcon?.dispose();
    _trayIcon = null;
    _trayMenu?.dispose();
    _trayMenu = null;
    _launchAtLogin?.dispose();
    _launchAtLogin = null;
    super.dispose();
  }

  Future<void> initialize() async {
    try {
      await _loadAndApply();
    } catch (error) {
      debugPrint('[WindowsIntegration] init failed: $error');
    }
  }
}

/// 应用启动参数；Windows runner 会把命令行参数传给 Dart 入口。
final appLaunchArgumentsProvider = Provider<List<String>>((ref) => const []);

final windowsIntegrationProvider = StateNotifierProvider<
    WindowsIntegrationController, WindowsIntegrationSettings>((ref) {
  final controller = WindowsIntegrationController(
    launchedByAutostart:
        ref.read(appLaunchArgumentsProvider).contains('--autostart'),
    readMode: () => ref.read(coreControllerProvider).status.mode,
    readRunning: () =>
        ref.read(coreControllerProvider).status.state == CoreState.running,
    readCurrentProfileName: () {
      final id = ref.read(currentProfileIdProvider);
      final list = ref.read(profilesProvider).valueOrNull;
      if (list == null || list.isEmpty) return null;
      if (id == null) return list.first.name;
      for (final p in list) {
        if (p.id == id) return p.name;
      }
      return list.first.name;
    },
    onSetMode: (mode) => ref.read(coreControllerProvider.notifier).setMode(mode),
    onQuickTest: () =>
        ref.read(healthCheckControllerProvider.notifier).run(showProgress: true),
    onToggleConnect: () async {
      final core = ref.read(coreControllerProvider);
      final notifier = ref.read(coreControllerProvider.notifier);
      if (core.status.state == CoreState.running) {
        await notifier.disconnect();
        return;
      }
      final profiles = await ref.read(profilesProvider.future);
      if (profiles.isEmpty) return;
      final id = ref.read(currentProfileIdProvider);
      final target = profiles.firstWhere(
        (p) => p.id == id,
        orElse: () => profiles.first,
      );
      await notifier.connect(target);
    },
  );
  if (Platform.isWindows) {
    unawaited(controller.initialize());
    ref.listen<ProxyMode>(
      coreControllerProvider.select((s) => s.status.mode),
      (_, _) => controller.rebuildTrayMenu(),
    );
    ref.listen<CoreState>(
      coreControllerProvider.select((s) => s.status.state),
      (_, _) => controller.rebuildTrayMenu(),
    );
    ref.listen<String?>(
      currentProfileIdProvider,
      (_, _) => controller.rebuildTrayMenu(),
    );
  }
  return controller;
});
