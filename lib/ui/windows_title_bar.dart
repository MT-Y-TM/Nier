import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme_system/app_theme_settings.dart';

/// 与 `windows/runner/flutter_window.cpp` 中的 `nier/window` 通道通信。
class WindowsTitleBarBridge {
  WindowsTitleBarBridge._();

  static const _channel = MethodChannel('nier/window');
  static final _droppedFilesController =
      StreamController<List<String>>.broadcast();
  static bool _handlerRegistered = false;
  static bool? _lastDark;
  static bool? _lastCustom;
  static String? _lastRadii;
  static bool? _lastFollowCursor;

  /// Windows 原生拖入文件事件流（用于应用分流拖入 `.lnk` / `.exe`）。
  static Stream<List<String>> get onFilesDropped {
    _ensureHandler();
    return _droppedFilesController.stream;
  }

  static void _ensureHandler() {
    if (_handlerRegistered || !Platform.isWindows) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onFilesDropped') {
        final raw = call.arguments;
        if (raw is List) {
          final paths = raw
              .whereType<String>()
              .where((s) => s.trim().isNotEmpty)
              .toList(growable: false);
          if (paths.isNotEmpty) {
            _droppedFilesController.add(paths);
          }
        }
      }
    });
  }

  // Win32 WM_NCHITTEST 缩放边缘常量
  static const int htLeft = 10;
  static const int htRight = 11;
  static const int htTop = 12;
  static const int htTopLeft = 13;
  static const int htTopRight = 14;
  static const int htBottom = 15;
  static const int htBottomLeft = 16;
  static const int htBottomRight = 17;

  static Future<void> sync({
    required bool dark,
    required bool custom,
    double topLeft = 0,
    double topRight = 0,
    double bottomLeft = 0,
    double bottomRight = 0,
    bool followCursor = false,
  }) async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      if (_lastDark != dark) {
        _lastDark = dark;
        await _channel.invokeMethod<void>('setDarkTitleBar', dark);
      }
      if (_lastCustom != custom) {
        _lastCustom = custom;
        await _channel.invokeMethod<void>('setCustomTitleBar', custom);
      }
      final radiiKey = '$topLeft,$topRight,$bottomLeft,$bottomRight';
      if (_lastRadii != radiiKey) {
        _lastRadii = radiiKey;
        await _channel.invokeMethod<void>(
          'setWindowCornerRadii',
          <double>[topLeft, topRight, bottomLeft, bottomRight],
        );
      }
      if (_lastFollowCursor != followCursor) {
        _lastFollowCursor = followCursor;
        await _channel.invokeMethod<void>(
          'setWindowAnimFollowCursor',
          followCursor,
        );
      }
    } catch (_) {
      // 忽略测试环境或不支持平台
    }
  }

  static Future<void> startDrag() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('startDrag');
    } catch (_) {}
  }

  static Future<void> startResize(int edge) async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('startResize', edge);
    } catch (_) {}
  }

  static Future<void> minimize() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  static Future<void> toggleMaximize() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('toggleMaximize');
    } catch (_) {}
  }

  static Future<void> close() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('close');
    } catch (_) {}
  }

  /// 通知 Windows 回收进程空闲工作集内存（不影响子进程 mihomo 代理）。
  static Future<void> trimMemory() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('trimMemory');
    } catch (_) {}
  }

  /// 同步原生层「关闭窗口时隐藏到后台而不是退出」开关。
  static Future<void> setHideOnClose(bool hideOnClose) async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('setHideOnClose', hideOnClose);
    } catch (_) {}
  }

  /// 播放隐藏到托盘动画并隐藏窗口、回收空闲内存。
  static Future<void> hideToTray() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('hideToTray');
    } catch (_) {}
  }

  /// 播放从托盘恢复窗口动画并激活窗口。
  static Future<void> restoreFromTray() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('restoreFromTray');
    } catch (_) {}
  }

  /// 真正退出 Windows 进程（绕过 WM_CLOSE 隐藏拦截）。
  static Future<void> forceQuit() async {
    if (!Platform.isWindows) return;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('forceQuit');
    } catch (_) {}
  }
}

/// 在非原生标题栏模式下，用 Flutter 层透明热区接管四周与四角的拖拽缩放。
class WindowResizeHandles extends StatelessWidget {
  const WindowResizeHandles({required this.child, super.key});

  final Widget child;
  static const double _edge = 6;
  static const double _corner = 10;

  @override
  Widget build(BuildContext context) {
    Widget handle({
      required MouseCursor cursor,
      required int edge,
      double? left,
      double? right,
      double? top,
      double? bottom,
      double? width,
      double? height,
    }) {
      return Positioned(
        left: left,
        right: right,
        top: top,
        bottom: bottom,
        width: width,
        height: height,
        child: MouseRegion(
          cursor: cursor,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) =>
                unawaited(WindowsTitleBarBridge.startResize(edge)),
          ),
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        handle(
          cursor: SystemMouseCursors.resizeLeftRight,
          edge: WindowsTitleBarBridge.htLeft,
          left: 0,
          top: _corner,
          bottom: _corner,
          width: _edge,
        ),
        handle(
          cursor: SystemMouseCursors.resizeLeftRight,
          edge: WindowsTitleBarBridge.htRight,
          right: 0,
          top: _corner,
          bottom: _corner,
          width: _edge,
        ),
        handle(
          cursor: SystemMouseCursors.resizeUpDown,
          edge: WindowsTitleBarBridge.htTop,
          top: 0,
          left: _corner,
          right: _corner,
          height: _edge,
        ),
        handle(
          cursor: SystemMouseCursors.resizeUpDown,
          edge: WindowsTitleBarBridge.htBottom,
          bottom: 0,
          left: _corner,
          right: _corner,
          height: _edge,
        ),
        handle(
          cursor: SystemMouseCursors.resizeUpLeftDownRight,
          edge: WindowsTitleBarBridge.htTopLeft,
          left: 0,
          top: 0,
          width: _corner,
          height: _corner,
        ),
        handle(
          cursor: SystemMouseCursors.resizeUpRightDownLeft,
          edge: WindowsTitleBarBridge.htTopRight,
          right: 0,
          top: 0,
          width: _corner,
          height: _corner,
        ),
        handle(
          cursor: SystemMouseCursors.resizeUpRightDownLeft,
          edge: WindowsTitleBarBridge.htBottomLeft,
          left: 0,
          bottom: 0,
          width: _corner,
          height: _corner,
        ),
        handle(
          cursor: SystemMouseCursors.resizeUpLeftDownRight,
          edge: WindowsTitleBarBridge.htBottomRight,
          right: 0,
          bottom: 0,
          width: _corner,
          height: _corner,
        ),
      ],
    );
  }
}

/// Windows 自定义顶部标题栏：与主题背景（纯色 / 渐变 / 壁纸）无缝融合。
///
/// 在预览页中传 [interactive]: false，避免误触真正缩小/关闭主窗口。
class NierWindowTitleBar extends StatelessWidget {
  const NierWindowTitleBar({
    required this.settings,
    this.interactive = true,
    this.onClose,
    super.key,
  });

  final AppThemeSettings settings;
  final bool interactive;
  final VoidCallback? onClose;

  static const double height = 34;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = settings.titleBarButtonIconColorValue != null
        ? Color(settings.titleBarButtonIconColorValue!)
        : theme.colorScheme.onSurface;
    final hoverBg = settings.titleBarButtonHoverColorValue != null
        ? Color(settings.titleBarButtonHoverColorValue!)
        : fg.withValues(alpha: 0.14);
    final closeHoverBg = Color(settings.titleBarCloseHoverColorValue);
    final imagePath = settings.titleBarImagePath;
    final hasImage =
        imagePath != null && imagePath.isNotEmpty && File(imagePath).existsSync();
    final overlayColor = theme.brightness == Brightness.dark
        ? Colors.black
        : Colors.white;

    Widget? background;
    switch (settings.titleBarStyleMode) {
      case TitleBarStyleMode.solid:
        background = ColoredBox(color: Color(settings.titleBarSolidColorValue));
        break;
      case TitleBarStyleMode.gradient:
        final rad = settings.titleBarGradientAngle * math.pi / 180;
        final dx = math.cos(rad);
        final dy = math.sin(rad);
        final start = Color(settings.titleBarGradientStartColorValue);
        final end = Color(settings.titleBarGradientEndColorValue);
        final stop = settings.titleBarGradientStop.clamp(0.0, 1.0);
        final halfSoft = settings.titleBarGradientSoftness.clamp(0.02, 0.5);
        final s0 = (stop - halfSoft).clamp(0.0, 1.0);
        final s1 = (stop + halfSoft).clamp(0.0, 1.0);
        background = DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-dx, -dy),
              end: Alignment(dx, dy),
              colors: [start, end],
              stops: [s0, s1 <= s0 ? (s0 + 0.001).clamp(0.0, 1.0) : s1],
            ),
          ),
        );
        break;
      case TitleBarStyleMode.image when hasImage:
        // 使用 BoxFit + Alignment 直接渲染，保证铺满模式下任意偏移均无黑边，
        // 且与编辑页取景预览完全一致。
        background = LayoutBuilder(
          builder: (context, constraints) {
            final isCover =
                settings.titleBarImageFitMode == BackgroundImageFitMode.cover;
            final image = Transform.scale(
              scale: settings.titleBarImageScale,
              child: Transform.rotate(
                angle: settings.titleBarImageRotationDegrees * math.pi / 180,
                child: Image.file(
                  File(imagePath),
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                  fit: isCover ? BoxFit.cover : BoxFit.contain,
                  alignment: Alignment(
                    settings.titleBarImageOffsetX,
                    settings.titleBarImageOffsetY,
                  ),
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox.expand(),
                ),
              ),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                if (settings.titleBarImageBlurSigma > 0)
                  ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: settings.titleBarImageBlurSigma,
                      sigmaY: settings.titleBarImageBlurSigma,
                    ),
                    child: image,
                  )
                else
                  image,
                ColoredBox(
                  color: overlayColor.withValues(
                    alpha: settings.titleBarImageOverlayOpacity,
                  ),
                ),
              ],
            );
          },
        );
        break;
      default:
        background = null;
    }

    final barContent = Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: height,
        child: ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ?background,
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: interactive
                          ? (_) => unawaited(WindowsTitleBarBridge.startDrag())
                          : null,
                      onDoubleTap: interactive
                          ? () =>
                              unawaited(WindowsTitleBarBridge.toggleMaximize())
                          : null,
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
                    hoverColor: hoverBg,
                    onPressed: interactive
                        ? () => unawaited(WindowsTitleBarBridge.minimize())
                        : null,
                  ),
                  _TitleBarButton(
                    icon: Icons.crop_square,
                    tooltip: '最大化 / 还原',
                    color: fg,
                    hoverColor: hoverBg,
                    onPressed: interactive
                        ? () =>
                            unawaited(WindowsTitleBarBridge.toggleMaximize())
                        : null,
                  ),
                  _TitleBarButton(
                    icon: Icons.close,
                    tooltip: '关闭',
                    color: fg,
                    hoverColor: closeHoverBg,
                    hoverForeground: Colors.white,
                    onPressed: interactive
                        ? (onClose ??
                            () => unawaited(WindowsTitleBarBridge.close()))
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!interactive) {
      return IgnorePointer(child: barContent);
    }
    return barContent;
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
  final VoidCallback? onPressed;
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
        ? (widget.hoverColor ?? widget.color.withValues(alpha: 0.14))
        : Colors.transparent;
    final fg = _hovered
        ? (widget.hoverForeground ?? widget.color)
        : widget.color;
    return MouseRegion(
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
    );
  }
}
