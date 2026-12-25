import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../ui/windows_title_bar.dart';
import '../app_theme_settings.dart';
import '../background.dart';

/// 标题栏图片实时预览与编辑页。
///
/// 顶部提供「完整原图取景框」（高亮标出标题栏实际截取的水平条带），
/// 下方同步展示 1:1 真实高度的 `NierWindowTitleBar` 成品效果。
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
  Offset _dragStartOffset = Offset.zero;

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
            '完整取景预览（拖拽 / 滚轮 / 双指缩放，高亮框为标题栏实际显示区域）',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          // 完整原图取景框：不再把图片截成 34px 一条，方便看清整体构图。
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
                : ClipRect(
                    child: LayoutBuilder(
                    builder: (context, constraints) {
                      final boxW = constraints.maxWidth;
                      final boxH = constraints.maxHeight;
                      const bandHeight = NierWindowTitleBar.height;
                      final imageSettings = _settings.copyWith(
                        backgroundImagePath: path,
                        imageFitMode: _settings.titleBarImageFitMode,
                        imageScale: _settings.titleBarImageScale,
                        imageOffsetX: _settings.titleBarImageOffsetX,
                        imageOffsetY: _settings.titleBarImageOffsetY,
                        imageRotationDegrees:
                            _settings.titleBarImageRotationDegrees,
                        imageBlurSigma: _settings.titleBarImageBlurSigma,
                        imageOverlayOpacity:
                            _settings.titleBarImageOverlayOpacity,
                      );
                      final bandTop = (boxH - bandHeight) / 2;
                      final maskColor = Colors.black.withValues(alpha: 0.45);
                      final overlayColor = theme.brightness == Brightness.dark
                          ? Colors.black
                          : Colors.white;

                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onScaleStart: (_) {
                          _dragStartScale = _settings.titleBarImageScale;
                          _dragStartOffset = Offset(
                            _settings.titleBarImageOffsetX,
                            _settings.titleBarImageOffsetY,
                          );
                        },
                        onScaleUpdate: (details) {
                          setState(() {
                            _settings = _settings.copyWith(
                              titleBarImageScale:
                                  (_dragStartScale * details.scale)
                                      .clamp(0.5, 12),
                              titleBarImageOffsetX: (_dragStartOffset.dx +
                                      details.focalPointDelta.dx * 2 / boxW)
                                  .clamp(-1, 1),
                              titleBarImageOffsetY: (_dragStartOffset.dy +
                                      details.focalPointDelta.dy * 2 / boxH)
                                  .clamp(-1, 1),
                            );
                          });
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            // 与背景编辑页、实际标题栏完全共用 ThemeImageLayer。
                            ThemeImageLayer(
                              settings: imageSettings,
                              imageProvider: FileImage(File(path)),
                              baseColor: theme.colorScheme.surface,
                              overlayColor: overlayColor,
                            ),
                            // 上下暗遮罩，突出中间实际标题栏取景带。
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              height: bandTop,
                              child: ColoredBox(color: maskColor),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: bandTop,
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
                ? ClipRect(
                    child: NierWindowTitleBar(
                      settings: _settings,
                      interactive: false,
                    ),
                  )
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
