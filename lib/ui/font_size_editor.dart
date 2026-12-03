import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/font_size_settings.dart';

/// 浮动的字体大小编辑按钮，以及当前页面的文字编辑浮层。
class FontSizeEditorLayer extends ConsumerStatefulWidget {
  const FontSizeEditorLayer({
    required this.pageId,
    required this.pageKey,
    super.key,
  });

  final String pageId;
  final GlobalKey pageKey;

  @override
  ConsumerState<FontSizeEditorLayer> createState() =>
      _FontSizeEditorLayerState();
}

class _FontSizeEditorLayerState extends ConsumerState<FontSizeEditorLayer> {
  bool _editing = false;
  Offset? _dragPosition;
  Timer? _overrideTimer;
  String _lastSignature = '';
  bool _hadOverrides = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleApply());
    _overrideTimer = Timer.periodic(
      const Duration(milliseconds: 350),
      (_) => _applyOverrides(),
    );
  }

  @override
  void didUpdateWidget(covariant FontSizeEditorLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageId != widget.pageId) {
      _editing = false;
      _lastSignature = '';
      _hadOverrides = false;
    }
  }

  @override
  void dispose() {
    _overrideTimer?.cancel();
    super.dispose();
  }

  Offset _buttonPosition(FontSizeSettings settings, Size size) {
    final current = _dragPosition;
    final raw = current ??
        Offset(
          settings.buttonX ?? size.width - 76,
          settings.buttonY ?? size.height - 190,
        );
    return Offset(
      raw.dx.clamp(8, size.width - 60),
      raw.dy.clamp(8, size.height - 60),
    );
  }

  void _scheduleApply() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _applyOverrides();
    });
  }

  void _applyOverrides() {
    final settings = ref.read(fontSizeSettingsProvider);
    final overrides = settings.textScales[widget.pageId];
    final hasOverrides = overrides != null && overrides.isNotEmpty;
    if (!hasOverrides && !_hadOverrides) return;
    _hadOverrides = hasOverrides;
    final root = widget.pageKey.currentContext?.findRenderObject();
    if (root == null) return;
    final base = settings.globalScale * settings.pageScale(widget.pageId);
    void visit(RenderObject object) {
      if (object is RenderParagraph) {
        final text = object.text.toPlainText().trim();
        final factor = overrides?[text] ?? 1;
        final target = base * factor;
        final current = object.textScaler.scale(1);
        if ((current - target).abs() > 0.001) {
          object.textScaler = TextScaler.linear(target);
        }
      }
      object.visitChildren(visit);
    }

    visit(root);
  }

  void _onPointerUp(PointerUpEvent event) {
    if (!_editing) return;
    final box = widget.pageKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final local = box.globalToLocal(event.position);
    if (!(Offset.zero & box.size).contains(local)) return;
    final result = BoxHitTestResult();
    box.hitTest(result, position: local);
    RenderParagraph? paragraph;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderParagraph) {
        paragraph = target;
        break;
      }
    }
    if (paragraph != null) {
      _editText(paragraph);
    } else {
      _editPage();
    }
  }

  Future<void> _editText(RenderParagraph paragraph) async {
    final text = paragraph.text.toPlainText().trim();
    if (text.isEmpty) {
      await _editPage();
      return;
    }
    final settings = ref.read(fontSizeSettingsProvider);
    final value = await _showScaleDialog(
      title: '调整文字大小',
      subtitle: text.length > 64 ? '${text.substring(0, 64)}…' : text,
      initial: settings.textScale(widget.pageId, text),
    );
    if (value == null || !mounted) return;
    await ref
        .read(fontSizeSettingsProvider.notifier)
        .setTextScale(widget.pageId, text, value);
    _scheduleApply();
  }

  Future<void> _editPage() async {
    final settings = ref.read(fontSizeSettingsProvider);
    final value = await _showScaleDialog(
      title: '调整「${fontSizePageLabels[widget.pageId] ?? '本页'}」字体大小',
      subtitle: '只影响当前页面，其它页面保持不变',
      initial: settings.pageScale(widget.pageId),
    );
    if (value == null || !mounted) return;
    await ref
        .read(fontSizeSettingsProvider.notifier)
        .setPageScale(widget.pageId, value);
  }

  Future<double?> _showScaleDialog({
    required String title,
    required String subtitle,
    required double initial,
  }) {
    var value = initial;
    return showDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                subtitle,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Text('${(value * 100).round()}%'),
              Slider(
                value: value.clamp(0.7, 1.5),
                min: 0.7,
                max: 1.5,
                divisions: 16,
                label: '${(value * 100).round()}%',
                onChanged: (next) => setLocal(() => value = next),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                setLocal(() => value = 1);
              },
              child: const Text('恢复 100%'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, value),
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(fontSizeSettingsProvider);
    final size = MediaQuery.sizeOf(context);
    final position = _buttonPosition(settings, size);
    final signature =
        '${widget.pageId}|${settings.globalScale}|${settings.pageScale(widget.pageId)}|${settings.textScales[widget.pageId]}';
    if (signature != _lastSignature) {
      _lastSignature = signature;
      _scheduleApply();
    }

    final button = Material(
      elevation: 8,
      color: _editing
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.surfaceContainerHigh,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () {
          setState(() => _editing = !_editing);
          _scheduleApply();
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Icon(
            Icons.format_size,
            size: 22,
            color: _editing
                ? Theme.of(context).colorScheme.onPrimary
                : Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );

    return Positioned.fill(
      child: Stack(
        children: [
          if (_editing)
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerUp: _onPointerUp,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.5),
                      width: 2,
                    ),
                    color: Theme.of(context).colorScheme.primary
                        .withValues(alpha: 0.025),
                  ),
                ),
              ),
            ),
          if (_editing)
            Positioned(
              top: 12,
              left: 16,
              right: 80,
              child: IgnorePointer(
                child: Material(
                  elevation: 2,
                  borderRadius: BorderRadius.circular(8),
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Text(
                      '点击文字单独调整；点击空白调整整个「${fontSizePageLabels[widget.pageId] ?? '当前'}」页面',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: position.dx,
            top: position.dy,
            child: GestureDetector(
              onPanUpdate: (details) {
                final current = _dragPosition ??
                    Offset(
                      settings.buttonX ?? size.width - 76,
                      settings.buttonY ?? size.height - 190,
                    );
                final next = current + details.delta;
                setState(() {
                  _dragPosition = Offset(
                    next.dx.clamp(8, size.width - 60),
                    next.dy.clamp(8, size.height - 60),
                  );
                });
              },
              onPanEnd: (_) {
                final pos = _dragPosition;
                if (pos == null) return;
                ref
                    .read(fontSizeSettingsProvider.notifier)
                    .setButtonPosition(pos.dx, pos.dy);
              },
              child: Tooltip(
                message: '字体大小编辑（可拖动）',
                child: button,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
