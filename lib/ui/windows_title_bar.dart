import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme_system/app_theme_settings.dart';

/// 与 `windows/runner/flutter_window.cpp` 中的 `nier/window` 通道通信。
class WindowsTitleBarBridge {
  WindowsTitleBarBridge._();

  static const _channel = MethodChannel('nier/window');
  static bool? _lastDark;
  static bool? _lastCustom;

  static Future<void> sync({
    required bool dark,
    required bool custom,
  }) async {
    if (!Platform.isWindows) return;
    try {
      if (_lastDark != dark) {
        _lastDark = dark;
        await _channel.invokeMethod<void>('setDarkTitleBar', dark);
      }
      if (_lastCustom != custom) {
        _lastCustom = custom;
        await _channel.invokeMethod<void>('setCustomTitleBar', custom);
      }
    } catch (_) {
      // 忽略测试环境或不支持平台
    }
  }

  static Future<void> startDrag() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('startDrag');
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<void> toggleMaximize() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('toggleMaximize');
    } catch (_) {}
  }

  static Future<void> close() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }
}

/// Windows 自定义顶部标题栏：与主题背景（纯色 / 渐变 / 壁纸）无缝融合。
class NierWindowTitleBar extends StatelessWidget {
  const NierWindowTitleBar({
    required this.settings,
    super.key,
  });

  final AppThemeSettings settings;

  static const double height = 34;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = theme.colorScheme.onSurface;
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => unawaited(WindowsTitleBarBridge.startDrag()),
                onDoubleTap: () =>
                    unawaited(WindowsTitleBarBridge.toggleMaximize()),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Image.asset(
                          'assests/app_logo.png',
                          width: 16,
                          height: 16,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Nier',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _TitleBarButton(
              icon: Icons.remove,
              tooltip: '最小化',
              color: fg,
              onPressed: () => unawaited(WindowsTitleBarBridge.minimize()),
            ),
            _TitleBarButton(
              icon: Icons.crop_square,
              tooltip: '最大化 / 还原',
              color: fg,
              onPressed: () => unawaited(WindowsTitleBarBridge.toggleMaximize()),
            ),
            _TitleBarButton(
              icon: Icons.close,
              tooltip: '关闭',
              color: fg,
              hoverColor: const Color(0xFFE81123),
              hoverForeground: Colors.white,
              onPressed: () => unawaited(WindowsTitleBarBridge.close()),
            ),
          ],
        ),
      ),
    );
  }
}

class _TitleBarButton extends StatefulWidget {
  const _TitleBarButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.hoverColor,
    this.hoverForeground,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onPressed;
  final Color? hoverColor;
  final Color? hoverForeground;

  @override
  State<_TitleBarButton> createState() => _TitleBarButtonState();
}

class _TitleBarButtonState extends State<_TitleBarButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? (widget.hoverColor ?? widget.color.withValues(alpha: 0.12))
        : Colors.transparent;
    final fg = _hovered
        ? (widget.hoverForeground ?? widget.color)
        : widget.color;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            width: 44,
            height: NierWindowTitleBar.height,
            color: bg,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 16, color: fg),
          ),
        ),
      ),
    );
  }
}
