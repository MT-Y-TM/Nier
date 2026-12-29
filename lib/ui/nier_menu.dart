import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../services/ui_motion_settings.dart';
import '../theme_system/theme_system.dart';
import 'fancy_motion.dart';

/// 液态玻璃操作菜单项。
class NierMenuItem<T> {
  const NierMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.selected = false,
    this.destructive = false,
    this.enabled = true,
    this.dividerBefore = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool selected;
  final bool destructive;
  final bool enabled;
  final bool dividerBefore;
}

/// 液态玻璃 + 果冻弹性弹出菜单（对应 Liquid Glass Menu 风格）。
///
/// - 圆角跟随主题设置中的 `cornerRadius`；
/// - 展开时从触发按钮所在角落以果冻弹簧（`JellyMotion.bouncyCurve`）弹出；
/// - 支持图标、选中态勾选、危险操作高亮与分组分隔线。
class NierMenuButton<T> extends ConsumerStatefulWidget {
  const NierMenuButton({
    super.key,
    required this.items,
    required this.onSelected,
    this.icon = const Icon(Icons.more_vert_rounded),
    this.child,
    this.tooltip,
    this.enabled = true,
    this.menuWidth = 196,
  });

  final List<NierMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final Widget icon;
  final Widget? child;
  final String? tooltip;
  final bool enabled;
  final double menuWidth;

  @override
  ConsumerState<NierMenuButton<T>> createState() => _NierMenuButtonState<T>();
}

class _NierMenuButtonState<T> extends ConsumerState<NierMenuButton<T>>
    with SingleTickerProviderStateMixin {
  OverlayEntry? _entry;
  bool _open = false;
  bool _pressed = false;
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    reverseDuration: const Duration(milliseconds: 160),
  );

  @override
  void dispose() {
    _removeOverlay(immediate: true);
    _anim.dispose();
    super.dispose();
  }

  void _toggle() {
    if (!widget.enabled || widget.items.isEmpty) return;
    if (_open) {
      _close();
    } else {
      _show();
    }
  }

  void _show() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    final origin = box.localToGlobal(Offset.zero);
    final triggerSize = box.size;
    final screen = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);

    const gap = 6.0;
    const edge = 10.0;
    final menuWidth = widget.menuWidth.clamp(140.0, screen.width - edge * 2);

    final spaceBelow =
        screen.height - padding.bottom - (origin.dy + triggerSize.height) - gap;
    final spaceAbove = origin.dy - padding.top - gap;
    final openUpward = spaceBelow < 180 && spaceAbove > spaceBelow;
    final maxHeight =
        (openUpward ? spaceAbove : spaceBelow).clamp(110.0, 360.0);

    // 默认右对齐触发按钮；若左侧空间不足则自动改为左对齐。
    final alignRight = (origin.dx + triggerSize.width - menuWidth) >= edge;
    double left =
        alignRight ? origin.dx + triggerSize.width - menuWidth : origin.dx;
    left = left.clamp(edge, screen.width - menuWidth - edge);

    final top = openUpward ? null : origin.dy + triggerSize.height + gap;
    final bottom = openUpward ? (screen.height - origin.dy + gap) : null;

    final fancy = ref.read(fancyAnimationsProvider);
    final radius = ref.read(themeSettingsProvider).cornerRadius;

    _entry = OverlayEntry(
      builder: (_) => _NierMenuOverlay<T>(
        animation: _anim,
        fancy: fancy,
        left: left,
        top: top,
        bottom: bottom,
        width: menuWidth,
        maxHeight: maxHeight,
        cornerRadius: radius,
        scaleOrigin: Alignment(
          alignRight ? 1.0 : -1.0,
          openUpward ? 1.0 : -1.0,
        ),
        openUpward: openUpward,
        items: widget.items,
        onDismiss: _close,
        onSelect: (value) {
          _close();
          widget.onSelected(value);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fancy = ref.watch(fancyAnimationsProvider);
    final isCustomChild = widget.child != null;
    final radius = ref.watch(themeSettingsProvider).cornerRadius;

    Widget trigger;
    if (isCustomChild) {
      trigger = Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: widget.enabled ? _toggle : null,
          child: widget.child,
        ),
      );
    } else {
      trigger = IconButton(
        tooltip: widget.tooltip,
        onPressed: widget.enabled ? _toggle : null,
        icon: widget.icon,
        style: IconButton.styleFrom(
          backgroundColor: _open
              ? theme.colorScheme.primary.withValues(alpha: 0.14)
              : Colors.transparent,
        ),
      );
    }

    if (isCustomChild && widget.tooltip != null) {
      trigger = Tooltip(message: widget.tooltip!, child: trigger);
    }

    return GestureDetector(
      onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onTapCancel: () {
        if (_pressed) setState(() => _pressed = false);
      },
      onTapUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: _pressed
            ? (isCustomChild ? 0.96 : 0.88)
            : (_open ? 1.03 : 1.0),
        duration: fancy
            ? const Duration(milliseconds: 220)
            : const Duration(milliseconds: 80),
        curve: fancy ? JellyMotion.bouncyCurve : Curves.easeOut,
        child: trigger,
      ),
    );
  }
}

class _NierMenuOverlay<T> extends StatelessWidget {
  const _NierMenuOverlay({
    required this.animation,
    required this.fancy,
    required this.left,
    required this.top,
    required this.bottom,
    required this.width,
    required this.maxHeight,
    required this.cornerRadius,
    required this.scaleOrigin,
    required this.openUpward,
    required this.items,
    required this.onDismiss,
    required this.onSelect,
  });

  final Animation<double> animation;
  final bool fancy;
  final double left;
  final double? top;
  final double? bottom;
  final double width;
  final double maxHeight;
  final double cornerRadius;
  final Alignment scaleOrigin;
  final bool openUpward;
  final List<NierMenuItem<T>> items;
  final VoidCallback onDismiss;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final outerRadius = BorderRadius.circular(cornerRadius);
    final innerRadius =
        BorderRadius.circular((cornerRadius - 4).clamp(4.0, 22.0));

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

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onDismiss,
          ),
        ),
        Positioned(
          left: left,
          top: top,
          bottom: bottom,
          width: width,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final s = scaleAnim.value;
              final f = fadeAnim.value.clamp(0.0, 1.0);
              final scale = 0.76 + 0.24 * s;
              final slideY = (openUpward ? 1 : -1) * (1 - s) * 8.0;
              return Opacity(
                opacity: f,
                child: Transform.translate(
                  offset: Offset(0, slideY),
                  child: Transform.scale(
                    scale: scale,
                    alignment: scaleOrigin,
                    child: child,
                  ),
                ),
              );
            },
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: BoxConstraints(maxHeight: maxHeight),
                decoration: BoxDecoration(
                  borderRadius: outerRadius,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.44 : 0.18),
                      blurRadius: 26,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: outerRadius,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh.withValues(
                          alpha: dark ? 0.78 : 0.85,
                        ),
                        borderRadius: outerRadius,
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: dark ? 0.16 : 0.72,
                          ),
                          width: 1,
                        ),
                      ),
                      child: ListView(
                        padding: const EdgeInsets.all(6),
                        shrinkWrap: true,
                        children: [
                          for (final item in items) ...[
                            if (item.dividerBefore)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                child: Divider(
                                  height: 1,
                                  color: scheme.outlineVariant
                                      .withValues(alpha: 0.55),
                                ),
                              ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 1.5),
                              child: Material(
                                color: item.selected
                                    ? scheme.primary.withValues(alpha: 0.14)
                                    : Colors.transparent,
                                borderRadius: innerRadius,
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  borderRadius: innerRadius,
                                  onTap: item.enabled
                                      ? () => onSelect(item.value)
                                      : null,
                                  child: Opacity(
                                    opacity: item.enabled ? 1.0 : 0.42,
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
                                              size: 18,
                                              color: item.destructive
                                                  ? scheme.error
                                                  : item.selected
                                                      ? scheme.primary
                                                      : scheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 10),
                                          ],
                                          Expanded(
                                            child: Text(
                                              item.label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                color: item.destructive
                                                    ? scheme.error
                                                    : item.selected
                                                        ? scheme.primary
                                                        : scheme.onSurface,
                                                fontWeight: item.selected
                                                    ? FontWeight.w600
                                                    : FontWeight.normal,
                                              ),
                                            ),
                                          ),
                                          if (item.selected) ...[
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
                              ),
                            ),
                          ],
                        ],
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
