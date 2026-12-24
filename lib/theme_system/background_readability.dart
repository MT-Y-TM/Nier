import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import 'contrast_theme.dart';

/// 背景可读性分析结果：主色、平均亮度、建议前景色，以及浅/深色模式所需的自适应遮罩强度。
class BackgroundReadability {
  const BackgroundReadability({
    required this.dominantColor,
    required this.meanLuminance,
    required this.foreground,
    required this.readableFraction,
    this.lightVeilOpacity = 0,
    this.darkVeilOpacity = 0,
  });

  final Color dominantColor;
  final double meanLuminance;
  final Color foreground;
  final double readableFraction;

  /// 浅色模式下为保证深色文字（WCAG 4.5:1）可读，需额外叠加的白色遮罩透明度。
  final double lightVeilOpacity;

  /// 深色模式下为保证浅色文字（WCAG 4.5:1）可读，需额外叠加的黑色遮罩透明度。
  final double darkVeilOpacity;

  /// 根据当前亮暗模式返回所需的自适应遮罩透明度。
  double veilOpacityFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkVeilOpacity : lightVeilOpacity;

  factory BackgroundReadability.forColor(Color color) =>
      analyzeBackgroundPixels(
        Uint8List.fromList([
          color.r.mul255,
          color.g.mul255,
          color.b.mul255,
          color.a.mul255,
        ]),
      );
}

extension on double {
  int get mul255 => (this * 255).round().clamp(0, 255);
}

/// 计算两种颜色的 WCAG 对比度。
double backgroundContrastRatio(Color a, Color b) {
  final left = a.computeLuminance();
  final right = b.computeLuminance();
  return (math.max(left, right) + 0.05) / (math.min(left, right) + 0.05);
}

/// 分析最终绘制出来的像素，而不是未经裁切的原始图片。
/// 按覆盖率判断可读性，并计算浅色/深色模式下达到 WCAG 4.5:1 所需的最小遮罩透明度。
BackgroundReadability analyzeBackgroundPixels(
  Uint8List rgba, {
  Color fallback = const Color(0xFFF4F7F8),
}) {
  final histogram = <int, List<int>>{};
  var whiteReadable = 0;
  var blackReadable = 0;
  var luminanceSum = 0.0;
  var count = 0;
  final fallbackR = fallback.r * 255;
  final fallbackG = fallback.g * 255;
  final fallbackB = fallback.b * 255;
  final pixelCount = rgba.length ~/ 4;
  final rList = Uint8List(pixelCount);
  final gList = Uint8List(pixelCount);
  final bList = Uint8List(pixelCount);

  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final alpha = rgba[i + 3] / 255;
    final r = (rgba[i] * alpha + fallbackR * (1 - alpha)).round().clamp(0, 255);
    final g =
        (rgba[i + 1] * alpha + fallbackG * (1 - alpha)).round().clamp(0, 255);
    final b =
        (rgba[i + 2] * alpha + fallbackB * (1 - alpha)).round().clamp(0, 255);
    rList[count] = r;
    gList[count] = g;
    bList[count] = b;
    final luminance =
        0.2126 * _linearRgb[r] +
        0.7152 * _linearRgb[g] +
        0.0722 * _linearRgb[b];
    if (1.05 / (luminance + 0.05) >= 4.5) whiteReadable++;
    if ((luminance + 0.05) / 0.05 >= 4.5) blackReadable++;
    luminanceSum += luminance;
    final bucket = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    final bin = histogram.putIfAbsent(bucket, () => [0, 0, 0, 0]);
    bin[0]++;
    bin[1] += r;
    bin[2] += g;
    bin[3] += b;
    count++;
  }
  if (count == 0) return BackgroundReadability.forColor(fallback);
  final dominant = histogram.values.reduce((a, b) => a[0] >= b[0] ? a : b);
  final mean = luminanceSum / count;
  final white = whiteReadable == blackReadable
      ? 1.05 / (mean + 0.05) >= (mean + 0.05) / 0.05
      : whiteReadable > blackReadable;

  final lightVeil = _solveVeilOpacity(
    rList: rList,
    gList: gList,
    bList: bList,
    count: count,
    lightMode: true,
  );
  final darkVeil = _solveVeilOpacity(
    rList: rList,
    gList: gList,
    bList: bList,
    count: count,
    lightMode: false,
  );

  return BackgroundReadability(
    dominantColor: Color.fromARGB(
      255,
      dominant[1] ~/ dominant[0],
      dominant[2] ~/ dominant[0],
      dominant[3] ~/ dominant[0],
    ),
    meanLuminance: mean,
    foreground: white ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
    readableFraction: (white ? whiteReadable : blackReadable) / count,
    lightVeilOpacity: lightVeil,
    darkVeilOpacity: darkVeil,
  );
}

/// 二分求解最小遮罩透明度，使至少 96% 的像素在叠加遮罩后满足主题文字对比度要求：
/// - 浅色模式（白色遮罩）：目标背景相对亮度 >= 0.38（与深色文字满足 >= 4.5:1）
/// - 深色模式（黑色遮罩）：目标背景相对亮度 <= 0.13（与浅色文字满足 >= 4.5:1）
double _solveVeilOpacity({
  required Uint8List rList,
  required Uint8List gList,
  required Uint8List bList,
  required int count,
  required bool lightMode,
}) {
  const targetCoverage = 0.96;
  const maxVeil = 0.86;
  final requiredPixels = (count * targetCoverage).ceil();

  bool passes(double alpha) {
    final keep = 1.0 - alpha;
    final add = lightMode ? 255.0 * alpha : 0.0;
    var ok = 0;
    for (var i = 0; i < count; i++) {
      final r = (rList[i] * keep + add).round().clamp(0, 255);
      final g = (gList[i] * keep + add).round().clamp(0, 255);
      final b = (bList[i] * keep + add).round().clamp(0, 255);
      final lum =
          0.2126 * _linearRgb[r] +
          0.7152 * _linearRgb[g] +
          0.0722 * _linearRgb[b];
      if (lightMode ? lum >= 0.38 : lum <= 0.13) {
        ok++;
      }
    }
    return ok >= requiredPixels;
  }

  if (passes(0)) return 0;
  var low = 0.0;
  var high = maxVeil;
  for (var step = 0; step < 12; step++) {
    final mid = (low + high) / 2;
    if (passes(mid)) {
      high = mid;
    } else {
      low = mid;
    }
  }
  return high;
}

final _linearRgb = List<double>.generate(256, (byte) {
  final channel = byte / 255;
  return channel <= 0.04045
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}, growable: false);

/// 把背景分析结果传递给子树。
class WallpaperReadability extends InheritedWidget {
  const WallpaperReadability({
    required this.value,
    this.followWallpaper = false,
    required super.child,
    super.key,
  });

  final BackgroundReadability value;

  /// 是否启用「跟随壁纸」强制对比度主题；为 false 时保留用户选择的浅色/深色主题。
  final bool followWallpaper;

  static BackgroundReadability? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperReadability>()?.value;

  static bool isFollowingWallpaper(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<WallpaperReadability>()
          ?.followWallpaper ??
      false;

  @override
  bool updateShouldNotify(WallpaperReadability oldWidget) =>
      oldWidget.followWallpaper != followWallpaper ||
      oldWidget.value.foreground != value.foreground ||
      oldWidget.value.dominantColor != value.dominantColor ||
      oldWidget.value.lightVeilOpacity != value.lightVeilOpacity ||
      oldWidget.value.darkVeilOpacity != value.darkVeilOpacity;
}

/// 当开启「跟随壁纸」时套用动态对比度主题；
/// 默认（跟随系统 / 浅色 / 深色）保持原有亮暗主题不变，由背景自适应遮罩保障可读性。
class WallpaperRegion extends StatelessWidget {
  const WallpaperRegion({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final readability = WallpaperReadability.maybeOf(context);
    final followWallpaper = WallpaperReadability.isFollowingWallpaper(context);
    if (readability == null || !followWallpaper) return child;
    final base = Theme.of(context);
    return Theme(
      data: readableSurfaceTheme(base, readability),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: readability.foreground, shadows: const []),
        child: child,
      ),
    );
  }
}

class WallpaperText extends StatelessWidget {
  const WallpaperText(
    this.data, {
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    super.key,
  });
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final readability = WallpaperReadability.maybeOf(context);
    final followWallpaper = WallpaperReadability.isFollowingWallpaper(context);
    return Text(
      data,
      style: readability == null || !followWallpaper
          ? style
          : (style ?? const TextStyle()).copyWith(
              color: readability.foreground,
              shadows: const [],
            ),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

/// 背景绘制宿主：绘制背景层，采样像素得到可读性结果；
/// 在非「跟随壁纸」模式下自动叠加浅/深色自适应遮罩，既保留亮暗模式又保证文字清晰可读。
class BackgroundReadabilityHost extends StatefulWidget {
  const BackgroundReadabilityHost({
    required this.background,
    required this.child,
    this.followWallpaper = false,
    this.onBackgroundPainted,
    super.key,
  });
  final Widget background;
  final Widget child;
  final bool followWallpaper;
  final ValueChanged<RenderRepaintBoundary>? onBackgroundPainted;

  @override
  State<BackgroundReadabilityHost> createState() =>
      _BackgroundReadabilityHostState();
}

class _BackgroundReadabilityHostState extends State<BackgroundReadabilityHost> {
  BackgroundReadability? _value;
  RenderRepaintBoundary? _boundary;
  var _revision = 0;
  var _scheduled = false;
  var _capturing = false;

  void _painted(RenderRepaintBoundary boundary) {
    widget.onBackgroundPainted?.call(boundary);
    _boundary = boundary;
    _revision++;
    _schedule();
  }

  void _schedule() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && !_capturing) unawaited(_capture());
    });
  }

  Future<void> _capture() async {
    final boundary = _boundary;
    if (boundary == null || !boundary.attached || boundary.size.isEmpty) return;
    final revision = _revision;
    _capturing = true;
    ui.Image? image;
    try {
      // 最多 64x64 像素，与屏幕 DPI 和原图尺寸无关。
      image = await boundary.toImage(
        pixelRatio: math.min(1, 64 / boundary.size.longestSide),
      );
      final bytes = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (bytes == null || !mounted || revision != _revision) return;
      final result = analyzeBackgroundPixels(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
      final previous = _value;
      final veilChanged =
          previous == null ||
          (previous.lightVeilOpacity - result.lightVeilOpacity).abs() > 0.015 ||
          (previous.darkVeilOpacity - result.darkVeilOpacity).abs() > 0.015;
      if (veilChanged ||
          previous.foreground != result.foreground ||
          previous.dominantColor != result.dominantColor) {
        setState(() => _value = result);
      } else {
        _value = result;
      }
    } catch (_) {
      // 渲染后端不支持回读时保持上一次的可读性结果。
    } finally {
      image?.dispose();
      _capturing = false;
      if (mounted && revision != _revision) {
        _schedule();
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final readability =
        _value ?? BackgroundReadability.forColor(theme.colorScheme.surface);
    final veilOpacity = widget.followWallpaper
        ? 0.0
        : readability.veilOpacityFor(theme.brightness);
    final veilColor = (isDark ? Colors.black : Colors.white).withValues(
      alpha: veilOpacity,
    );

    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.topLeft,
      children: [
        _ReadabilityBoundary(onPaint: _painted, child: widget.background),
        if (veilOpacity > 0)
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              color: veilColor,
            ),
          ),
        WallpaperReadability(
          value: readability,
          followWallpaper: widget.followWallpaper,
          child: widget.child,
        ),
      ],
    );
  }
}

class _ReadabilityBoundary extends SingleChildRenderObjectWidget {
  const _ReadabilityBoundary({required this.onPaint, required super.child});
  final ValueChanged<RenderRepaintBoundary> onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _ReadabilityRenderBoundary(onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _ReadabilityRenderBoundary renderObject,
  ) => renderObject.onPaint = onPaint;
}

class _ReadabilityRenderBoundary extends RenderRepaintBoundary {
  _ReadabilityRenderBoundary(this.onPaint);
  ValueChanged<RenderRepaintBoundary> onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint(this);
  }
}
