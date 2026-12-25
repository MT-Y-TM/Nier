import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../ui/windows_title_bar.dart';
import '../app_theme_settings.dart';

/// 标题栏图片实时预览与编辑页。
///
/// - 上方「完整取景预览」完整显示原图（无黑边/无截断），高亮条带指示当前垂直偏移截取的区域；
/// - 下方同步展示 1:1 真实高度的 `NierWindowTitleBar` 成品效果（不可误触窗口按钮）；
/// - 拖拽采用增量偏移（修复反复回弹重置的问题）。
class TitleBarImageEditorPage extends StatefulWidget {
  const TitleBarImageEditorPage({
    required this.initialSettings,
    super.key,
  });

  final AppThemeSettings initialSettings;

  @override
  State<TitleBarImageEditorPage> createState() =>
      _TitleBarImageEditorPageState();
}

class _TitleBarImageEditorPageState extends State<TitleBarImageEditorPage> {
  late AppThemeSettings _settings = widget.initialSettings.copyWith(
    titleBarStyleMode: TitleBarStyleMode.image,
  );
  double _dragStartScale = 1;

  void _reset() {
    setState(() {
      _settings = _settings.copyWith(
        titleBarImageFitMode: BackgroundImageFitMode.cover,
        titleBarImageScale: 1,
        titleBarImageOffsetX: 0,
        titleBarImageOffsetY: 0,
        titleBarImageRotationDegrees: 0,
        titleBarImageBlurSigma: 0,
        titleBarImageOverlayOpacity: 0.15,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final path = _settings.titleBarImagePath;
    final hasImage =
        path != null && path.isNotEmpty && File(path).existsSync();

    return Scaffold(
      appBar: AppBar(title: const Text('编辑标题栏图片')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '完整取景预览（拖拽调整取景位置，双指缩放）',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: 220,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.hardEdge,
            child: !hasImage
                ? const Center(child: Text('还没有选择标题栏图片'))
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final boxW = constraints.maxWidth;
                      final boxH = constraints.maxHeight;
                      const bandHeight = NierWindowTitleBar.height;
                      final maxTop = (boxH - bandHeight).clamp(0.0, boxH);
                      // offsetY: -1 (顶) -> 0 (中) -> +1 (底)
                      final bandTop =
                          ((_settings.titleBarImageOffsetY + 1) / 2) * maxTop;
                      final maskColor = Colors.black.withValues(alpha: 0.48);
                      final overlayColor = theme.brightness == Brightness.dark
                          ? Colors.black
                          : Colors.white;

                      final previewImage = Transform.scale(
                        scale: _settings.titleBarImageScale,
                        child: Transform.rotate(
                          angle: _settings.titleBarImageRotationDegrees *
                              math.pi /
                              180,
                          child: Image.file(
                            File(path),
                            width: boxW,
                            height: boxH,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) =>
                                const Center(child: Icon(Icons.broken_image)),
                          ),
                        ),
                      );

                      final blurredImage = _settings.titleBarImageBlurSigma > 0
                          ? ImageFiltered(
                              imageFilter: ImageFilter.blur(
                                sigmaX: _settings.titleBarImageBlurSigma,
                                sigmaY: _settings.titleBarImageBlurSigma,
                              ),
                              child: previewImage,
                            )
                          : previewImage;

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: (_) {
                          _dragStartScale = _settings.titleBarImageScale;
                        },
                        onScaleUpdate: (details) {
                          setState(() {
                            // 使用当前偏移 + 本帧增量 focalPointDelta，避免反复重置回起点。
                            final nextX = (_settings.titleBarImageOffsetX +
                                    details.focalPointDelta.dx * 2 / boxW)
                                .clamp(-1.0, 1.0);
                            final nextY = (_settings.titleBarImageOffsetY +
                                    details.focalPointDelta.dy * 2 / boxH)
                                .clamp(-1.0, 1.0);
                            _settings = _settings.copyWith(
                              titleBarImageScale: details.scale == 1.0
                                  ? _settings.titleBarImageScale
                                  : (_dragStartScale * details.scale)
                                      .clamp(0.5, 12.0),
                              titleBarImageOffsetX: nextX,
                              titleBarImageOffsetY: nextY,
                            );
                          });
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            blurredImage,
                            ColoredBox(
                              color: overlayColor.withValues(
                                alpha: _settings.titleBarImageOverlayOpacity,
                              ),
                            ),
                            if (bandTop > 0)
                              Positioned(
                                left: 0,
                                right: 0,
                                top: 0,
                                height: bandTop,
                                child: ColoredBox(color: maskColor),
                              ),
                            if (boxH - bandTop - bandHeight > 0)
                              Positioned(
                                left: 0,
                                right: 0,
                                top: bandTop + bandHeight,
                                bottom: 0,
                                child: ColoredBox(color: maskColor),
                              ),
                            Positioned(
                              left: 0,
                              right: 0,
                              top: bandTop,
                              height: bandHeight,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.symmetric(
                                    horizontal: BorderSide(
                                      color: theme.colorScheme.primary,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 12),
          Text(
            '实际标题栏效果（1:1 比例）',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.hardEdge,
            child: hasImage
                ? NierWindowTitleBar(settings: _settings, interactive: false)
                : const SizedBox(height: NierWindowTitleBar.height),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(child: Text('填充方式')),
                      SegmentedButton<BackgroundImageFitMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: BackgroundImageFitMode.contain,
                            label: Text('适应'),
                          ),
                          ButtonSegment(
                            value: BackgroundImageFitMode.cover,
                            label: Text('铺满'),
                          ),
                        ],
                        selected: {_settings.titleBarImageFitMode},
                        onSelectionChanged: (v) => setState(() {
                          _settings = _settings.copyWith(
                            titleBarImageFitMode: v.first,
                          );
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _slider(
                    '缩放倍数',
                    _settings.titleBarImageScale,
                    0.5,
                    12,
                    '${_settings.titleBarImageScale.toStringAsFixed(1)}×',
                    (v) => setState(() {
                      _settings = _settings.copyWith(titleBarImageScale: v);
                    }),
                  ),
                  _slider(
                    '水平偏移',
                    _settings.titleBarImageOffsetX,
                    -1,
                    1,
                    _settings.titleBarImageOffsetX.toStringAsFixed(2),
                    (v) => setState(() {
                      _settings = _settings.copyWith(titleBarImageOffsetX: v);
                    }),
                  ),
                  _slider(
                    '垂直偏移',
                    _settings.titleBarImageOffsetY,
                    -1,
                    1,
                    _settings.titleBarImageOffsetY.toStringAsFixed(2),
                    (v) => setState(() {
                      _settings = _settings.copyWith(titleBarImageOffsetY: v);
                    }),
                  ),
                  _slider(
                    '旋转角度',
                    _settings.titleBarImageRotationDegrees,
                    0,
                    360,
                    '${_settings.titleBarImageRotationDegrees.round()}°',
                    (v) => setState(() {
                      _settings = _settings.copyWith(
                        titleBarImageRotationDegrees: v,
                      );
                    }),
                  ),
                  _slider(
                    '模糊强度',
                    _settings.titleBarImageBlurSigma,
                    0,
                    20,
                    _settings.titleBarImageBlurSigma.toStringAsFixed(1),
                    (v) => setState(() {
                      _settings = _settings.copyWith(
                        titleBarImageBlurSigma: v,
                      );
                    }),
                  ),
                  _slider(
                    '遮罩强度',
                    _settings.titleBarImageOverlayOpacity,
                    0,
                    0.85,
                    _settings.titleBarImageOverlayOpacity.toStringAsFixed(2),
                    (v) => setState(() {
                      _settings = _settings.copyWith(
                        titleBarImageOverlayOpacity: v,
                      );
                    }),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _reset,
                        icon: const Icon(Icons.restart_alt_outlined),
                        label: const Text('重置参数'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(_settings),
                        child: const Text('保存标题栏'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    String text,
    ValueChanged<double> onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(text),
          ],
        ),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
      ],
    );
  }
}
