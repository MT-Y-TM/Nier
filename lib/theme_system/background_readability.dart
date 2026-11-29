import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'contrast_theme.dart';

/// 背景可读性分析结果：主色、平均亮度和建议的前景色。
class BackgroundReadability {
  const BackgroundReadability({
    required this.dominantColor,
    required this.meanLuminance,
    required this.foreground,
    required this.readableFraction,
  });

  final Color dominantColor;
  final double meanLuminance;
  final Color foreground;
  final double readableFraction;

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
/// 按覆盖率判断可读性，避免少量高光被当成整张浅色壁纸。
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
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final alpha = rgba[i + 3] / 255;
    final r = (rgba[i] * alpha + fallbackR * (1 - alpha)).round();
    final g = (rgba[i + 1] * alpha + fallbackG * (1 - alpha)).round();
    final b = (rgba[i + 2] * alpha + fallbackB * (1 - alpha)).round();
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
  );
}

final _linearRgb = List<double>.generate(256, (byte) {
  final channel = byte / 255;
  return channel <= 0.04045
      ? channel / 12.92
      : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
}, growable: false);

/// 把背景分析结果传递给透明内容，让文字自动选择黑/白前景色。
class WallpaperReadability extends InheritedWidget {
  const WallpaperReadability({
    required this.value,
    required super.child,
    super.key,
  });

  final BackgroundReadability value;

  static BackgroundReadability? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WallpaperReadability>()?.value;

  @override
  bool updateShouldNotify(WallpaperReadability oldWidget) =>
      oldWidget.value.foreground != value.foreground ||
      oldWidget.value.dominantColor != value.dominantColor;
}

/// 只给透明内容套用可读性主题；卡片、按钮、对话框保持原有配色。
class WallpaperRegion extends StatelessWidget {
  const WallpaperRegion({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final readability = WallpaperReadability.maybeOf(context);
    if (readability == null) return child;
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
    return Text(
      data,
      style: readability == null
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

/// 背景绘制宿主：绘制背景层，采样像素得到可读性结果，再渲染内容。
class BackgroundReadabilityHost extends StatefulWidget {
  const BackgroundReadabilityHost({
    required this.background,
    required this.child,
    this.onBackgroundPainted,
    super.key,
  });
  final Widget background;
  final Widget child;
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
      if (_value?.foreground != result.foreground ||
          _value?.dominantColor != result.dominantColor) {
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
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    alignment: Alignment.topLeft,
    children: [
      _ReadabilityBoundary(onPaint: _painted, child: widget.background),
      WallpaperReadability(
        value:
            _value ??
            BackgroundReadability.forColor(
              Theme.of(context).colorScheme.surface,
            ),
        child: widget.child,
      ),
    ],
  );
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
