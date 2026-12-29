import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../ui/fancy_motion.dart';
import 'app_theme_settings.dart';
import 'glass_input.dart';

Map<TargetPlatform, PageTransitionsBuilder> _pageTransitionBuilders(
  bool fancyAnimations,
) {
  final builders = <TargetPlatform, PageTransitionsBuilder>{
    ...const PageTransitionsTheme().builders,
  };
  if (fancyAnimations) {
    for (final platform in TargetPlatform.values) {
      builders[platform] = const FancyPageTransitionsBuilder();
    }
  } else {
    // 桌面端页面共享同一张壁纸，默认缩放转场会出现类似卡顿的重绘。
    builders[TargetPlatform.windows] = const _ImmediatePageTransitionsBuilder();
    // Android 默认转场会在壁纸上盖一层不透明表面，这里改用透明内容层。
    builders[TargetPlatform.android] = const _FadePageTransitionsBuilder();
  }
  return builders;
}
/// 根据亮暗模式和用户主题设置构建 Nier 的完整 [ThemeData]。
///
/// 与 next_ddl 一致：`scaffoldBackgroundColor` 保持透明，背景由
/// `NierThemeBackground` / `NierThemeAppShell` 绘制在页面下层。
/// Windows 上显式选择系统中文字体，避免 Flutter 桌面端默认字体回退导致
/// 中文/日文/韩文渲染不一致。与 LocalSend 的做法一致。
String? resolveNierFontFamily(AppThemeSettings settings) =>
    settings.fontFamily ?? _platformDefaultFontFamily();

List<String> nierFontFallback() {
  if (Platform.isWindows) {
    return const ['Microsoft YaHei UI', 'Segoe UI', 'sans-serif'];
  }
  if (Platform.isAndroid) {
    return const ['Noto Sans CJK SC', 'Roboto', 'sans-serif'];
  }
  return const ['Noto Sans', 'sans-serif'];
}

String? _platformDefaultFontFamily() {
  if (!Platform.isWindows) return null;
  final locale = Platform.localeName.toLowerCase();
  if (locale.startsWith('ja')) return 'Yu Gothic UI';
  if (locale.startsWith('ko')) return 'Malgun Gothic';
  if (locale.startsWith('zh')) {
    if (locale.contains('-hk') || locale.contains('-tw') || locale.contains('-mo')) {
      return 'Microsoft JhengHei UI';
    }
    return 'Microsoft YaHei UI';
  }
  return 'Segoe UI Variable Display';
}
ThemeData buildNierTheme(
  Brightness brightness,
  AppThemeSettings settings, {
  bool fancyAnimations = false,
}) {
  final seed = Color(settings.seedColorValue);
  final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  final isDark = brightness == Brightness.dark;
  final radius = BorderRadius.circular(settings.cornerRadius);

  final fontFamily = resolveNierFontFamily(settings);
  final fontFallback = nierFontFallback();
  final theme = ThemeData(
    useMaterial3: true,
    // 与 LocalSend 一致：桌面端也使用标准密度，避免 Windows 默认 compact
    // 让文字和控件看起来比手机端更小。
    visualDensity: VisualDensity.standard,
    extensions: [
      InputGlassTheme(
        enabled: settings.liquidGlassInputsEnabled,
        radius: settings.cornerRadius,
        parameters: settings.liquidGlassSettings,
      ),
    ],
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
    scaffoldBackgroundColor: Colors.transparent,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: _pageTransitionBuilders(fancyAnimations),
    ),
    appBarTheme: AppBarTheme(
      elevation: 0,
      centerTitle: false,
      backgroundColor: scheme.surface.withValues(alpha: isDark ? 0.88 : 0.92),
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      color: scheme.surface.withValues(alpha: isDark ? 0.88 : 0.94),
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surface.withValues(alpha: isDark ? 0.72 : 0.80),
      border: OutlineInputBorder(borderRadius: radius),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.primary, width: 1.8),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: scheme.error, width: 1.8),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surface.withValues(alpha: isDark ? 0.72 : 0.80),
      selectedColor: scheme.secondaryContainer.withValues(alpha: isDark ? 0.88 : 0.92),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    snackBarTheme: SnackBarThemeData(
      shape: RoundedRectangleBorder(borderRadius: radius),
      behavior: SnackBarBehavior.floating,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface.withValues(alpha: isDark ? 0.88 : 0.94),
      indicatorColor: scheme.primary.withValues(alpha: 0.18),
      elevation: 0,
      height: 64,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 42)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.secondaryContainer.withValues(alpha: isDark ? 0.90 : 0.94);
          }
          if (states.contains(WidgetState.disabled)) {
            return scheme.surface.withValues(alpha: isDark ? 0.55 : 0.65);
          }
          return scheme.surface.withValues(alpha: isDark ? 0.75 : 0.84);
        }),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radius),
        ),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.4),
      thickness: 1,
    ),
  );
  return theme.copyWith(
    textTheme: theme.textTheme.apply(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
    ),
    primaryTextTheme: theme.primaryTextTheme.apply(
      fontFamily: fontFamily,
      fontFamilyFallback: fontFallback,
    ),
  );
}

/// Android 关闭「更好看的动画」时使用的淡入转场。
///
/// 页面共享壁纸且 Scaffold 透明，FadeForwards 默认会同时显示新旧页面，
/// 看起来像旧页面残留。这里在 push 时隐藏旧页面，只让新页面淡入。
class _FadePageTransitionsBuilder extends PageTransitionsBuilder {
  const _FadePageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      (
        BuildContext context,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
        bool allowSnapshotting,
        Widget? child,
      ) {
        if (child == null) return const SizedBox.shrink();
        if (secondaryAnimation.status == AnimationStatus.forward) {
          return Offstage(offstage: true, child: child);
        }
        return child;
      };

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (secondaryAnimation.status == AnimationStatus.forward) {
      return Offstage(offstage: true, child: child);
    }
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      return child;
    }
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      child: child,
    );
  }
}
class _ImmediatePageTransitionsBuilder extends PageTransitionsBuilder {
  const _ImmediatePageTransitionsBuilder();

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}
