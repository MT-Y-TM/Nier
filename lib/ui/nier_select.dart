import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../services/ui_motion_settings.dart';
import '../theme_system/theme_system.dart';
import 'fancy_motion.dart';

/// 下拉选项定义。
class NierSelectItem<T> {
  const NierSelectItem({
    required this.value,
    required this.label,
    this.icon,
  });

  final T value;
  final String label;
  final IconData? icon;
}

/// 液态玻璃 + 果冻弹性下拉选择框。
///
/// - 圆角严格跟随主题设置中的 `cornerRadius`；
/// - 展开菜单带 `BackdropFilter` 磨砂玻璃与细微高光描边；
/// - 按下缩放回弹，展开时从触发锚点以果冻弹簧（`JellyMotion.bouncyCurve`）弹出。
class NierSelect<T> extends ConsumerStatefulWidget {
  const NierSelect({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.labelText,
    this.hintText = '请选择',
    this.compact = false,
    this.enabled = true,
  });

  final T value;
  final List<NierSelectItem<T>> items;
  final ValueChanged<T>? onChanged;
  final String? labelText;
  final String hintText;

  /// 紧凑模式（用于 `ListTile.trailing` 等小空间）。
  final bool compact;
  final bool enabled;

  @override
  ConsumerState<NierSelect<T>> createState() => _NierSelectState<T>();
}

class _NierSelectState<T> extends ConsumerState<NierSelect<T>>
    with SingleTickerProviderStateMixin {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _entry;
  bool _open = false;
  bool _pressed = false;
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
    reverseDuration: const Duration(milliseconds: 170),
  );

  @override
  void dispose() {
    _removeOverlay(immediate: true);
    _anim.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!widget.enabled || widget.onChanged == null) return;
    if (_open) {
      _close();
    } else {
      _show();
    }
  }

  void _show() {
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    final triggerSize = renderBox.size;
    final triggerTopLeft = renderBox.localToGlobal(Offset.zero);
    final screenSize = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.paddingOf(context);

    const maxMenuHeight = 320.0;
    const menuGap = 6.0;
    final spaceBelow =
        screenSize.height - viewPadding.bottom - (triggerTopLeft.dy + triggerSize.height) - menuGap;
    final spaceAbove = triggerTopLeft.dy - viewPadding.top - menuGap;
    final openUpward = spaceBelow < 180 && spaceAbove > spaceBelow;
    final availableHeight = (openUpward ? spaceAbove : spaceBelow).clamp(120.0, maxMenuHeight);

    final minWidth = widget.compact ? 148.0 : triggerSize.width;
    final menuWidth = minWidth.clamp(120.0, screenSize.width - 24.0);
    double leftOffset = 0;
    if (triggerTopLeft.dx + menuWidth > screenSize.width - 12) {
      leftOffset = (screenSize.width - 12) - (triggerTopLeft.dx + menuWidth);
    }
    if (triggerTopLeft.dx + leftOffset < 12) {
      leftOffset = 12 - triggerTopLeft.dx;
    }

    final fancy = ref.read(fancyAnimationsProvider);
    final radius = ref.read(themeSettingsProvider).cornerRadius;

    _entry = OverlayEntry(
      builder: (overlayContext) => _NierSelectOverlay<T>(
        link: _layerLink,
        animation: _anim,
        fancy: fancy,
        triggerSize: triggerSize,
        menuWidth: menuWidth,
        maxMenuHeight: availableHeight,
        leftOffset: leftOffset,
        openUpward: openUpward,
        gap: menuGap,
        cornerRadius: radius,
        items: widget.items,
        selectedValue: widget.value,
        onDismiss: _close,
        onSelect: (val) {
          _close();
          if (val != widget.value) {
            widget.onChanged?.call(val);
          }
        },
      ),
    );
    overlay.insert(_entry!);
    setState(() => _open = true);
    if (fancy) {
      _anim.forward(from: 0);
    } else {
      _anim.value = 1;
    }
  }

  void _close() {
    if (!_open) return;
    setState(() => _open = false);
    final fancy = ref.read(fancyAnimationsProvider);
    if (!fancy) {
      _removeOverlay(immediate: true);
      return;
    }
    _anim.reverse().whenComplete(() {
      if (mounted && !_open) {
        _removeOverlay(immediate: true);
      }
    });
  }

  void _removeOverlay({bool immediate = false}) {
    final entry = _entry;
    _entry = null;
    if (entry != null && immediate) {
      entry.remove();
    }
  }

  NierSelectItem<T>? get _selectedItem {
    for (final item in widget.items) {
      if (item.value == widget.value) return item;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final fancy = ref.watch(fancyAnimationsProvider);
    final radius = ref.watch(themeSettingsProvider).cornerRadius;
    final selected = _selectedItem;
    final effectiveRadius = BorderRadius.circular(radius);

    final borderColor = _open
        ? scheme.primary
        : scheme.outlineVariant.withValues(alpha: dark ? 0.8 : 0.9);
    final bgColor = dark
        ? scheme.surfaceContainerHighest.withValues(alpha: _open ? 0.72 : 0.45)
        : scheme.surfaceContainerLow.withValues(alpha: _open ? 0.95 : 0.75);

    final trigger = CompositedTransformTarget(
      link: _layerLink,
      child: GestureDetector(
        onTapDown: widget.enabled
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapCancel: () {
          if (_pressed) setState(() => _pressed = false);
        },
        onTapUp: (_) {
          if (_pressed) setState(() => _pressed = false);
        },
        child: AnimatedScale(
          scale: _pressed ? 0.965 : (_open ? 1.01 : 1.0),
          duration: fancy
              ? const Duration(milliseconds: 220)
              : const Duration(milliseconds: 80),
          curve: fancy ? JellyMotion.bouncyCurve : Curves.easeOut,
          child: Material(
            color: bgColor,
            shape: RoundedRectangleBorder(
              borderRadius: effectiveRadius,
              side: BorderSide(
                color: borderColor,
                width: _open ? 1.5 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.enabled ? _toggle : null,
              borderRadius: effectiveRadius,
              child: Padding(
                padding: widget.compact
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 7)
                    : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  mainAxisSize:
                      widget.compact ? MainAxisSize.min : MainAxisSize.max,
                  children: [
                    if (selected?.icon != null) ...[
                      Icon(
                        selected!.icon,
                        size: widget.compact ? 16 : 18,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (widget.compact)
                      Flexible(
                        child: Text(
                          selected?.label ?? widget.hintText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: selected == null
                                ? scheme.onSurfaceVariant
                                : scheme.onSurface,
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: Text(
                          selected?.label ?? widget.hintText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: selected == null
                                ? scheme.onSurfaceVariant
                                : scheme.onSurface,
                          ),
                        ),
                      ),
                    const SizedBox(width: 6),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0.0,
                      duration: fancy
                          ? const Duration(milliseconds: 300)
                          : const Duration(milliseconds: 120),
                      curve: fancy ? JellyMotion.bouncyCurve : Curves.easeOut,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: widget.compact ? 18 : 20,
                        color: _open
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.labelText == null || widget.compact) {
      return trigger;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 5),
          child: Text(
            widget.labelText!,
            style: theme.textTheme.labelMedium?.copyWith(
              color: _open ? scheme.primary : scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        trigger,
      ],
    );
  }
}

class _NierSelectOverlay<T> extends StatelessWidget {
  const _NierSelectOverlay({
    required this.link,
    required this.animation,
    required this.fancy,
    required this.triggerSize,
    required this.menuWidth,
    required this.maxMenuHeight,
    required this.leftOffset,
    required this.openUpward,
    required this.gap,
    required this.cornerRadius,
    required this.items,
    required this.selectedValue,
    required this.onDismiss,
    required this.onSelect,
  });

  final LayerLink link;
  final Animation<double> animation;
  final bool fancy;
  final Size triggerSize;
  final double menuWidth;
  final double maxMenuHeight;
  final double leftOffset;
  final bool openUpward;
  final double gap;
  final double cornerRadius;
  final List<NierSelectItem<T>> items;
  final T selectedValue;
  final VoidCallback onDismiss;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final outerRadius = BorderRadius.circular(cornerRadius);
    final innerRadius =
        BorderRadius.circular((cornerRadius - 3).clamp(4.0, 24.0));

    final scaleAnim = fancy
        ? CurvedAnimation(
            parent: animation,
            curve: JellyMotion.bouncyCurve,
            reverseCurve: Curves.easeInCubic,
          )
        : animation;
    final fadeAnim = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    final anchor = openUpward ? Alignment.topLeft : Alignment.bottomLeft;
    final followerAnchor =
        openUpward ? Alignment.bottomLeft : Alignment.topLeft;
    final offset = Offset(leftOffset, openUpward ? -gap : gap);

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onDismiss,
          ),
        ),
        CompositedTransformFollower(
          link: link,
          showWhenUnlinked: false,
          targetAnchor: anchor,
          followerAnchor: followerAnchor,
          offset: offset,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final s = scaleAnim.value;
              final f = fadeAnim.value.clamp(0.0, 1.0);
              final scaleY = 0.78 + 0.22 * s;
              final scaleX = 0.94 + 0.06 * s;
              final slideY = (openUpward ? 1 : -1) * (1 - s) * 8.0;
              return Opacity(
                opacity: f,
                child: Transform.translate(
                  offset: Offset(0, slideY),
                  child: Transform.scale(
                    scaleX: scaleX,
                    scaleY: scaleY,
                    alignment: openUpward
                        ? Alignment.bottomCenter
                        : Alignment.topCenter,
                    child: child,
                  ),
                ),
              );
            },
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: menuWidth,
                constraints: BoxConstraints(maxHeight: maxMenuHeight),
                decoration: BoxDecoration(
                  borderRadius: outerRadius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.42 : 0.16),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: outerRadius,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh.withValues(
                          alpha: dark ? 0.80 : 0.86,
                        ),
                        borderRadius: outerRadius,
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: dark ? 0.16 : 0.72,
                          ),
                          width: 1,
                        ),
                      ),
                      child: ListView.builder(
                        padding: const EdgeInsets.all(6),
                        shrinkWrap: true,
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final selected = item.value == selectedValue;
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1.5),
                            child: Material(
                              color: selected
                                  ? scheme.primary.withValues(alpha: 0.15)
                                  : Colors.transparent,
                              borderRadius: innerRadius,
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                borderRadius: innerRadius,
                                onTap: () => onSelect(item.value),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 9,
                                  ),
                                  child: Row(
                                    children: [
                                      if (item.icon != null) ...[
                                        Icon(
                                          item.icon,
                                          size: 17,
                                          color: selected
                                              ? scheme.primary
                                              : scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                            color: selected
                                                ? scheme.primary
                                                : scheme.onSurface,
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                      if (selected) ...[
                                        const SizedBox(width: 6),
                                        Icon(
                                          Icons.check_rounded,
                                          size: 17,
                                          color: scheme.primary,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
