import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/shell/main_shell.dart';
import 'providers.dart';
import 'ui/global_font.dart';
import 'ui/windows_title_bar.dart';
import 'services/app_performance_settings.dart';
import 'services/ui_motion_settings.dart';
import 'core/windows_bridge.dart';
import 'services/automation_scheduler.dart';
import 'services/windows_integration.dart';
import 'theme_system/theme_system.dart';

class NierApp extends ConsumerStatefulWidget {
  const NierApp({super.key});

  @override
  ConsumerState<NierApp> createState() => _NierAppState();
}

class _NierAppState extends ConsumerState<NierApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 即使用户停留在后台，也保持定时任务调度器存活。
    ref.read(automationSchedulerProvider);
    // Windows：初始化托盘、后台运行/启动项；隐藏到后台后内核仍继续运行。
    if (Platform.isWindows) {
      final integration = ref.read(windowsIntegrationProvider.notifier);
      ref.read(windowsIntegrationProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(integration.applyAutostartVisibility());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final backgrounded = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (state == AppLifecycleState.detached && Platform.isWindows) {
      final bridge = ref.read(bridgeProvider);
      if (bridge is WindowsNierBridge) {
        unawaited(bridge.disposeBridge());
      }
    }
    if (backgrounded) {
      // Windows 桌面端最小化时保留界面，避免恢复后重建导航栈。
      if (Platform.isWindows) return;
      if (!ref.read(releaseMemoryInBackgroundProvider)) return;
      // 释放图片缓存与界面树，保留代理内核与前台服务。
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      ref.read(appBackgroundedProvider.notifier).state = true;
    } else if (state == AppLifecycleState.resumed) {
      ref.read(appBackgroundedProvider.notifier).state = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(themeSettingsProvider);
    final themeMode = ref.watch(themeModeProvider);
    final fancyAnimations = ref.watch(fancyAnimationsProvider);

    return MaterialApp(
      title: 'Nier',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildNierTheme(
        Brightness.light,
        settings,
        fancyAnimations: fancyAnimations,
      ),
      darkTheme: buildNierTheme(
        Brightness.dark,
        settings,
        fancyAnimations: fancyAnimations,
      ),
      themeMode: themeMode,
      themeAnimationDuration: fancyAnimations
          ? const Duration(milliseconds: 420)
          : kThemeAnimationDuration,
      themeAnimationCurve:
          fancyAnimations ? Curves.easeOutCubic : Curves.easeInOut,
      builder: (context, child) {
        final effectiveDark = Theme.of(context).brightness == Brightness.dark;
        final isCustomBar = Platform.isWindows &&
            settings.titleBarStyleMode.isCustom;
        if (Platform.isWindows) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            unawaited(
              WindowsTitleBarBridge.sync(
                dark: effectiveDark,
                custom: isCustomBar,
                topLeft: settings.titleBarRadiusTopLeft,
                topRight: settings.titleBarRadiusTopRight,
                bottomLeft: settings.titleBarRadiusBottomLeft,
                bottomRight: settings.titleBarRadiusBottomRight,
              ),
            );
          });
        }
        final content = NierThemeAppShell(
          child: NierGlobalFont(
            child: Column(
              children: [
                if (isCustomBar) NierWindowTitleBar(settings: settings),
                Expanded(child: child ?? const SizedBox.shrink()),
              ],
            ),
          ),
        );
        return isCustomBar ? WindowResizeHandles(child: content) : content;
      },
      home: const MainShell(),
    );
  }
}
