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

  static const int _defaultMaxImageCacheCount = 1000;
  static const int _defaultMaxImageCacheBytes = 100 << 20;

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
      // Android / Windows 后台或最小化时统一释放 UI 树、图片缓存与多余日志，
      // 保留代理内核、VPN 与后台调度器正常运行。
      if (!Platform.isWindows && !ref.read(releaseMemoryInBackgroundProvider)) {
        return;
      }
      PaintingBinding.instance.imageCache
        ..maximumSize = 0
        ..maximumSizeBytes = 0
        ..clear()
        ..clearLiveImages();
      ref.read(coreControllerProvider.notifier).trimLogsForBackground();
      ref.read(appBackgroundedProvider.notifier).state = true;
      if (Platform.isWindows) {
        unawaited(WindowsTitleBarBridge.trimMemory());
      }
    } else if (state == AppLifecycleState.resumed) {
      PaintingBinding.instance.imageCache
        ..maximumSize = _defaultMaxImageCacheCount
        ..maximumSizeBytes = _defaultMaxImageCacheBytes;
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
        // 后台/最小化时卸载重型 UI 树（壁纸、液态玻璃、各页面列表与定时器）并停用 Ticker，
        // 只保留极轻占位，确保核心网络代理完全不受影响且大幅降低 GPU/内存占用。
        if (ref.watch(appBackgroundedProvider)) {
          return const TickerMode(
            enabled: false,
            child: SizedBox.shrink(),
          );
        }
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
                followCursor: settings.windowAnimFollowCursor,
              ),
            );
          });
        }
        final content = NierThemeAppShell(
          child: NierGlobalFont(
            child: Column(
              children: [
                if (isCustomBar)
                  NierWindowTitleBar(
                    settings: settings,
                    onClose: () => unawaited(
                      ref
                          .read(windowsIntegrationProvider.notifier)
                          .requestClose(),
                    ),
                  ),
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
