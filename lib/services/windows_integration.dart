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
import '../ui/windows_title_bar.dart';
import 'app_performance_settings.dart';
import 'health_check_controller.dart';
import 'kernel_settings.dart';
import 'profile_store.dart';
import 'single_instance.dart';
import 'windows_admin.dart';

/// 关闭窗口弹窗的选择结果。
class CloseWindowDecision {
  const CloseWindowDecision({
    required this.hideToTray,
    required this.remember,
  });

  /// true = 关闭窗口（隐藏到托盘后台并释放内存）；false = 停止程序（彻底退出）。
  final bool hideToTray;

  /// 是否记住本次选择，以后不再询问。
  final bool remember;
}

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
    this.onSelectProfile,
    this.onWindowHiddenChanged,
    this.readMode,
    this.readRunning,
    this.readCurrentProfileId,
    this.readProfiles,
  }) : super(const WindowsIntegrationSettings());

  /// 本次是否由开机启动项带着 --autostart 参数启动。
  final bool launchedByAutostart;

  final Future<void> Function(ProxyMode mode)? onSetMode;
  final Future<void> Function()? onQuickTest;
  final Future<void> Function()? onToggleConnect;
  final Future<void> Function(Profile profile)? onSelectProfile;
  final void Function(bool hidden)? onWindowHiddenChanged;
  final ProxyMode Function()? readMode;
  final bool Function()? readRunning;
  final String? Function()? readCurrentProfileId;
  final List<Profile> Function()? readProfiles;

  static const _backgroundKey = 'nier.windows.background';
  static const _trayKey = 'nier.windows.tray';
  static const _startupKey = 'nier.windows.startup';
  static const _closePromptedKey = 'nier.windows.closePrompted';

  bool _closePrompted = false;
  bool _askingCloseBehavior = false;

  /// 由 UI 层注册的关闭窗口询问回调。
  /// 返回 null 表示取消（不执行、不记录）；返回 [CloseWindowDecision] 表示用户已做选择。
  Future<CloseWindowDecision?> Function()? onAskCloseBehavior;

  Window? _window;
  TrayIcon? _trayIcon;
  Menu? _trayMenu;
  final List<Menu> _traySubmenus = [];
  LaunchAtLogin? _launchAtLogin;
  bool _ready = false;
  bool _quitting = false;
  bool _userRequestedShow = false;

  bool get ready => _ready;

  Future<void> _loadAndApply() async {
    if (!Platform.isWindows) return;

    final prefs = await SharedPreferences.getInstance();
    _closePrompted = prefs.getBool(_closePromptedKey) ?? false;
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
    unawaited(WindowsTitleBarBridge.setHideOnClose(
      _closePrompted && state.background && state.tray,
    ));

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
    event.request.cancel();
    unawaited(requestClose());
  }

  Future<void> _hideWindow() async {
    final window = _window;
    if (window == null) return;
    if (Platform.isWindows) {
      await WindowsTitleBarBridge.hideToTray();
      onWindowHiddenChanged?.call(true);
    } else {
      window.hide();
      onWindowHiddenChanged?.call(true);
      unawaited(WindowsTitleBarBridge.trimMemory());
    }
  }

  Future<void> _showWindow() async {
    final window = _window;
    if (window == null) return;
    _userRequestedShow = true;
    onWindowHiddenChanged?.call(false);
    if (Platform.isWindows) {
      await WindowsTitleBarBridge.restoreFromTray();
      window.focus();
    } else {
      if (window.isMinimized) window.restore();
      window.show();
      window.focus();
    }
  }

  Future<void> _initStartup(SharedPreferences prefs) async {
    final launcher = LaunchAtLogin.isSupported()
        ? LaunchAtLogin.createWithIdAndDisplayName('Nier', 'Nier')
        : null;
    if (launcher != null) {
      _launchAtLogin = launcher;
      launcher.setProgram(Platform.resolvedExecutable, const ['--autostart']);
    }
    final elevatedTask = await WindowsAdmin.isElevatedTaskEnabled();
    final actual = (launcher?.isEnabled ?? false) || elevatedTask;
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

    final profiles = readProfiles?.call() ?? const <Profile>[];
    final currentId = readCurrentProfileId?.call();
    final activeProfile = profiles.isEmpty
        ? null
        : profiles.firstWhere(
            (p) => p.id == currentId,
            orElse: () => profiles.first,
          );
    final submenuTitle = activeProfile != null
        ? '订阅配置：${activeProfile.name}'
        : '订阅配置：无';
    final profileSubmenu = Menu.create();
    final profileMenuItem = MenuItem.createWithLabelAndType(
      submenuTitle,
      MenuItemType.submenu,
    );
    final newSubmenus = <Menu>[];
    if (profileSubmenu != null && profileMenuItem != null) {
      newSubmenus.add(profileSubmenu);
      if (profiles.isEmpty) {
        final emptyItem = MenuItem.createWithLabelAndType(
          '暂无订阅配置',
          MenuItemType.normal,
        );
        if (emptyItem != null) {
          emptyItem.isEnabled = false;
          profileSubmenu.addItem(emptyItem);
        }
      } else {
        for (final profile in profiles) {
          final isCurrent = activeProfile != null && profile.id == activeProfile.id;
          final label = '${isCurrent ? '✓ ' : '   '}${profile.name}';
          final item = MenuItem.createWithLabelAndType(
            label,
            MenuItemType.normal,
          );
          if (item != null) {
            item.addListener((event) {
              if (event is MenuItemClickedEvent) {
                final handler = onSelectProfile;
                if (handler != null) {
                  unawaited(handler(profile).then((_) => rebuildTrayMenu()));
                }
              }
            });
            profileSubmenu.addItem(item);
          }
        }
      }
      profileMenuItem.submenu = profileSubmenu;
      menu.addItem(profileMenuItem);
    }

    final running = readRunning?.call() ?? false;
    addAction(running ? '停止连接' : '启动连接', () {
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
    final previousSubmenus = List<Menu>.from(_traySubmenus);
    _traySubmenus
      ..clear()
      ..addAll(newSubmenus);
    icon.setContextMenu(menu);
    _trayMenu = menu;
    previousMenu?.dispose();
    for (final sub in previousSubmenus) {
      sub.dispose();
    }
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
    if (Platform.isWindows) {
      unawaited(WindowsTitleBarBridge.forceQuit());
    } else {
      _window?.close();
    }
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

  /// 统一处理原生与自定义标题栏的关闭窗口请求。
  ///
  /// - 若未勾选「记住并以后不再询问」，则弹出询问框：取消 / 关闭窗口 / 停止程序；
  /// - 仅当用户勾选了「记住」并点击「关闭窗口」或「停止程序」时才持久化默认行为；
  /// - 点击「取消」绝不记录也不改变当前设置；
  /// - 关闭窗口（隐藏后台）时统一卸载 UI 树、释放图片缓存/日志并回收工作集内存。
  Future<void> requestClose() async {
    if (!Platform.isWindows || _quitting) return;
    if (!_closePrompted && onAskCloseBehavior != null) {
      if (_askingCloseBehavior) return;
      _askingCloseBehavior = true;
      try {
        await _showWindow();
        final decision = await onAskCloseBehavior?.call();
        if (decision == null) return;
        if (decision.remember) {
          _closePrompted = true;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool(_closePromptedKey, true);
          await setBackground(decision.hideToTray);
        }
        if (decision.hideToTray) {
          if (_trayIcon == null) {
            try {
              await _showTray();
            } catch (_) {
              await _quit();
              return;
            }
          }
          await _hideWindow();
        } else {
          await _quit();
        }
      } finally {
        _askingCloseBehavior = false;
      }
      return;
    }

    if (state.background && state.tray && _trayIcon != null) {
      await _hideWindow();
    } else {
      await _quit();
    }
  }

  /// 开启后关闭窗口将隐藏到后台；同时确保托盘图标可用。
  Future<String?> setBackground(bool enabled) async {
    if (!Platform.isWindows) return null;
    try {
      // 用户在设置页主动切换开关时，视为已明确关闭行为偏好，不再弹窗覆盖。
      _closePrompted = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_closePromptedKey, true);
      if (enabled) {
        await _showTray();
        state = state.copyWith(background: true, tray: true);
      } else {
        state = state.copyWith(background: false);
      }
      await _persist();
      unawaited(WindowsTitleBarBridge.setHideOnClose(
        _closePrompted && state.background && state.tray,
      ));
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
      unawaited(WindowsTitleBarBridge.setHideOnClose(_closePrompted && state.background && state.tray));
      return null;
    } catch (error) {
      return '托盘图标设置失败：$error';
    }
  }

  Future<String?> setStartup(bool enabled) async {
    if (!Platform.isWindows) return null;
    final launcher = _launchAtLogin;
    try {
      if (enabled) {
        final kernel = await kernelSettingsFromPrefs();
        if (kernel.tunEnabled) {
          final taskOk = await WindowsAdmin.enableElevatedTask(
            args: const ['--autostart'],
          );
          if (taskOk) {
            if (launcher != null && launcher.isEnabled) {
              launcher.disable();
            }
            state = state.copyWith(startup: true);
            await _persist();
            return null;
          }
          // 未获得管理员权限时退回普通自启（下次启动仍会按 TUN 标记自动弹 UAC）。
        } else {
          await WindowsAdmin.disableElevatedTask();
        }
        if (launcher == null) return '当前系统不支持开机自启动';
        launcher.setProgram(Platform.resolvedExecutable, const ['--autostart']);
        final ok = launcher.enable();
        if (!ok) return '开机自启动设置失败';
        state = state.copyWith(startup: launcher.isEnabled);
        await _persist();
        return null;
      } else {
        await WindowsAdmin.disableElevatedTask();
        if (launcher != null) {
          launcher.setProgram(
            Platform.resolvedExecutable,
            const ['--autostart'],
          );
          launcher.disable();
        }
        final stillElevated = await WindowsAdmin.isElevatedTaskEnabled();
        final actual = (launcher?.isEnabled ?? false) || stillElevated;
        state = state.copyWith(startup: actual);
        await _persist();
        if (actual) {
          return '关闭最高权限开机自启需要管理员权限';
        }
        return null;
      }
    } catch (error) {
      return '开机自启动设置失败：$error';
    }
  }

  /// 根据是否需要管理员权限（TUN 模式开关）同步开机自启方式：
  /// - 开启 TUN：优先使用计划任务 Highest 静默提权启动，并移除普通注册表自启避免双开；
  /// - 关闭 TUN（普通系统代理）：切回普通用户自启，不要求管理员权限。
  Future<void> syncStartupPrivilegeMode({required bool requireAdmin}) async {
    if (!Platform.isWindows || !state.startup) return;
    final launcher = _launchAtLogin;
    try {
      if (requireAdmin) {
        final taskOk = await WindowsAdmin.enableElevatedTask(
          args: const ['--autostart'],
        );
        if (taskOk && launcher != null && launcher.isEnabled) {
          launcher.disable();
        }
      } else {
        await WindowsAdmin.disableElevatedTask();
        if (launcher != null && !launcher.isEnabled) {
          launcher.setProgram(
            Platform.resolvedExecutable,
            const ['--autostart'],
          );
          launcher.enable();
        }
      }
    } catch (error) {
      debugPrint('[WindowsIntegration] syncStartupPrivilegeMode failed: $error');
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
    readCurrentProfileId: () => ref.read(currentProfileIdProvider),
    readProfiles: () =>
        ref.read(profilesProvider).valueOrNull ?? const <Profile>[],
    onSetMode: (mode) => ref.read(coreControllerProvider.notifier).setMode(mode),
    onQuickTest: () =>
        ref.read(healthCheckControllerProvider.notifier).run(showProgress: true),
    onSelectProfile: (profile) async {
      final previousId = ref.read(currentProfileIdProvider);
      await ref.read(currentProfileIdProvider.notifier).select(profile.id);
      if (ref.read(coreControllerProvider).status.state == CoreState.running) {
        final ok = await ref
            .read(coreControllerProvider.notifier)
            .reloadConfig(profile);
        if (!ok) {
          await ref.read(currentProfileIdProvider.notifier).select(previousId);
          debugPrint(
            '[WindowsIntegration] 切换订阅失败：${ref.read(coreControllerProvider).message ?? '热加载失败'}',
          );
        }
      }
    },
    onWindowHiddenChanged: (hidden) {
      if (hidden) {
        ref.read(coreControllerProvider.notifier).trimLogsForBackground();
      }
      ref.read(appBackgroundedProvider.notifier).state = hidden;
    },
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
    unawaited(controller.initialize().then((_) async {
      try {
        await ref.read(profilesProvider.future);
      } catch (_) {}
      controller.rebuildTrayMenu();
    }));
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
    ref.listen<AsyncValue<List<Profile>>>(
      profilesProvider,
      (_, _) => controller.rebuildTrayMenu(),
    );
  }
  return controller;
});
