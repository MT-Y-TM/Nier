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
    required this.showControls,
    super.key,
  });

  final String pageId;
  final GlobalKey pageKey;
  final bool showControls;

  @override
  ConsumerState<FontSizeEditorLayer> createState() =>
      _FontSizeEditorLayerState();
}

class _ScaleEditResult {
  const _ScaleEditResult({required this.value, this.followGlobal = false});

  final double value;
  final bool followGlobal;
}

class _FontSizeEditorLayerState extends ConsumerState<FontSizeEditorLayer> {
  bool _editing = false;
  Offset? _dragPosition;
  Timer? _overrideTimer;
  Timer? _hintTimer;
  bool _showHint = false;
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
    if (oldWidget.pageId != widget.pageId ||
        (oldWidget.showControls && !widget.showControls)) {
      _editing = false;
      _showHint = false;
      _hintTimer?.cancel();
      _lastSignature = '';
      _hadOverrides = false;
    }
  }

  @override
  void dispose() {
    _overrideTimer?.cancel();
    _hintTimer?.cancel();
    super.dispose();
  }

  void _toggleEditing() {
    final editing = !_editing;
    setState(() {
      _editing = editing;
      _showHint = editing;
    });
    _hintTimer?.cancel();
    if (editing) {
      _hintTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _showHint = false);
      });
    }
    _scheduleApply();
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
    final base = settings.effectivePageScale(widget.pageId);
    void visit(RenderObject object) {
      if (object is RenderParagraph) {
        final text = object.text.toPlainText().trim();
        final target = overrides?[text] ?? base;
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
    final locked = settings.textLocked(widget.pageId, text);
    final result = await _showScaleDialog(
      title: '调整文字大小',
      subtitle: text.length > 64 ? '${text.substring(0, 64)}…' : text,
      initial: settings.effectiveTextScale(widget.pageId, text),
      locked: locked,
    );
    if (result == null || !mounted) return;
    final notifier = ref.read(fontSizeSettingsProvider.notifier);
    if (result.followGlobal) {
      await notifier.clearTextScale(widget.pageId, text);
    } else {
      await notifier.setTextScale(widget.pageId, text, result.value);
    }
    _scheduleApply();
  }

  Future<void> _editPage() async {
    final settings = ref.read(fontSizeSettingsProvider);
    final locked = settings.pageLocked(widget.pageId);
    final result = await _showScaleDialog(
      title: '调整「${fontSizePageLabels[widget.pageId] ?? '本页'}」字体大小',
      subtitle: locked
          ? '本页已锁定，不随全局字体大小变化'
          : '本页当前跟随全局字体大小',
      initial: settings.effectivePageScale(widget.pageId),
      locked: locked,
    );
    if (result == null || !mounted) return;
    final notifier = ref.read(fontSizeSettingsProvider.notifier);
    if (result.followGlobal) {
      await notifier.clearPageScale(widget.pageId);
    } else {
      await notifier.setPageScale(widget.pageId, result.value);
    }
  }

  Future<_ScaleEditResult?> _showScaleDialog({
    required String title,
    required String subtitle,
    required double initial,
    required bool locked,
  }) {
    var value = initial;
    return showDialog<_ScaleEditResult>(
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
                value: value.clamp(0.4, 4),
                min: 0.4,
                max: 4,
                divisions: 36,
                label: '${(value * 100).round()}%',
                onChanged: (next) => setLocal(() => value = next),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                const _ScaleEditResult(value: 1, followGlobal: true),
              ),
              child: Text(locked ? '解除锁定，跟随全局' : '跟随全局'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                dialogContext,
                _ScaleEditResult(value: value),
              ),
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
        '${widget.pageId}|${settings.globalScale}|${settings.effectivePageScale(widget.pageId)}|${settings.textScales[widget.pageId]}';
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
    );

    return Positioned.fill(
      child: Stack(
        children: [
          if (widget.showControls && _editing)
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
          if (widget.showControls && _editing && _showHint)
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
          if (widget.showControls)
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
              onTap: _toggleEditing,
              onPanEnd: (_) {
                final pos = _dragPosition;
                if (pos == null) return;
                ref
                    .read(fontSizeSettingsProvider.notifier)
                    .setButtonPosition(pos.dx, pos.dy);
              },
              child: button,
            ),
          ),
        ],
      ),
    );
  }
}
