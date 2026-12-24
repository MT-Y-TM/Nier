import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_theme_settings.dart';
import 'glass_input.dart';
import 'theme_controller.dart';

/// 应用外壳：绘制主题背景，并给液态玻璃输入框提供壁纸采样层。
///
/// 典型接线方式：
/// ```dart
/// MaterialApp(
///   builder: (context, child) => NierThemeAppShell(child: child!),
/// )
/// ```
class NierThemeAppShell extends ConsumerWidget {
  const NierThemeAppShell({
    required this.child,
    this.background = const NierThemeBackground(),
    super.key,
  });

  final Widget background;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followWallpaper = ref.watch(followWallpaperBrightnessProvider);
    return InputGlassBackdropShell(
      background: background,
      followWallpaper: followWallpaper,
      child: child,
    );
  }
}

/// 按当前主题设置渲染背景层（纯色 / 渐变 / 图片）。
class NierThemeBackground extends ConsumerWidget {
  const NierThemeBackground({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(themeSettingsProvider);
    final followWallpaper = ref.watch(followWallpaperBrightnessProvider);
    final brightness = Theme.of(context).brightness;
    return _ThemeBackground(
      settings: settings,
      brightness: brightness,
      followWallpaper: followWallpaper,
    );
  }
}

class _ThemeBackground extends StatelessWidget {
  const _ThemeBackground({
    required this.settings,
    required this.brightness,
    required this.followWallpaper,
  });

  final AppThemeSettings settings;
  final Brightness brightness;
  final bool followWallpaper;

  @override
  Widget build(BuildContext context) {
    return switch (settings.backgroundMode) {
      ThemeBackgroundMode.gradient => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(settings.gradientStartColorValue),
              Color(settings.gradientEndColorValue),
            ],
          ),
        ),
      ),
      ThemeBackgroundMode.image => _ImageBackground(
        settings: settings,
        brightness: brightness,
        followWallpaper: followWallpaper,
      ),
      ThemeBackgroundMode.solid => ColoredBox(
        // 深色模式统一使用深色底，避免浅色纯色背景刺眼。
        color: !followWallpaper && brightness == Brightness.dark
            ? const Color(0xFF0F172A)
            : Color(settings.solidBackgroundColorValue),
      ),
    };
  }
}

/// 缓存当前壁纸的 [FileImage]，避免每次重建都重新解码。
class BackgroundImageProviderCache {
  String? _path;
  FileImage? _provider;

  FileImage providerFor(String path) {
    if (_path != path) {
      _path = path;
      _provider = FileImage(File(path));
    }
    return _provider!;
  }
}

class _ImageBackground extends StatefulWidget {
  const _ImageBackground({
    required this.settings,
    required this.brightness,
    required this.followWallpaper,
  });

  final AppThemeSettings settings;
  final Brightness brightness;
  final bool followWallpaper;

  @override
  State<_ImageBackground> createState() => _ImageBackgroundState();
}

/// 背景图片渲染层：实际背景与编辑预览共用，保证「所见即所得」。
///
/// 图片按原始比例（BoxFit.contain）铺在屏幕内，再由缩放/旋转/偏移参数变换；
/// 预览与最终背景使用完全相同的布局，避免出现预览正常、应用后被强行拉伸的情况。
class ThemeImageLayer extends StatelessWidget {
  const ThemeImageLayer({
    required this.settings,
    required this.imageProvider,
    this.baseColor,
    this.overlayColor,
    super.key,
  });

  final AppThemeSettings settings;
  final ImageProvider imageProvider;
  final Color? baseColor;
  final Color? overlayColor;

  @override
  Widget build(BuildContext context) {
    final effectiveOverlay =
        overlayColor ??
        (Theme.of(context).brightness == Brightness.light
            ? Colors.white
            : Colors.black);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final image = Transform.translate(
          offset: Offset(
            settings.imageOffsetX * width / 2,
            settings.imageOffsetY * height / 2,
          ),
          child: Transform.scale(
            scale: settings.imageScale,
            child: Transform.rotate(
              angle: settings.imageRotationDegrees * math.pi / 180,
              child: Image(
                image: imageProvider,
                // 关键：预览与背景都用 contain，不把原图强行拉伸到屏幕尺寸。
                fit: BoxFit.contain,
                width: width,
                height: height,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.expand(),
              ),
            ),
          ),
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: baseColor ?? Color(settings.solidBackgroundColorValue),
            ),
            ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: settings.imageBlurSigma,
                sigmaY: settings.imageBlurSigma,
              ),
              child: ClipRect(child: image),
            ),
            ColoredBox(
              color: effectiveOverlay.withValues(
                alpha: settings.imageOverlayOpacity,
              ),
            ),
          ],
        );
      },
    );
  }
}
class _ImageBackgroundState extends State<_ImageBackground> {
  static final BackgroundImageProviderCache _imageCache =
      BackgroundImageProviderCache();
  String? _precachedPath;

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final isDark = !widget.followWallpaper && widget.brightness == Brightness.dark;
    final fallbackBase = isDark
        ? const Color(0xFF0F172A)
        : Color(settings.solidBackgroundColorValue);
    final overlayColor =
        widget.followWallpaper || widget.brightness == Brightness.dark
        ? Colors.black
        : Colors.white;
    final path = settings.backgroundImagePath;
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      return ColoredBox(color: fallbackBase);
    }
    final imageProvider = _imageCache.providerFor(path);
    _precacheIfNeeded(path, imageProvider);
    return ThemeImageLayer(
      settings: settings,
      imageProvider: imageProvider,
      baseColor: fallbackBase,
      overlayColor: overlayColor,
    );
  }

  void _precacheIfNeeded(String path, ImageProvider<Object> imageProvider) {
    if (_precachedPath == path) {
      return;
    }
    _precachedPath = path;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      // 解码失败时由 Image.errorBuilder 渲染兜底颜色。
      precacheImage(imageProvider, context, onError: (_, _) {});
    });
  }
}
