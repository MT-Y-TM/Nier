import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:kyant_glass/kyant_glass.dart';

import 'background_readability.dart';
import 'liquid_glass_settings.dart';

/// 输入框液态玻璃主题扩展，由 [buildNierTheme] 注入。
class InputGlassTheme extends ThemeExtension<InputGlassTheme> {
  const InputGlassTheme({
    required this.enabled,
    required this.radius,
    this.parameters = const LiquidGlassSettings(),
  });
  final bool enabled;
  final double radius;
  final LiquidGlassSettings parameters;

  @override
  InputGlassTheme copyWith({
    bool? enabled,
    double? radius,
    LiquidGlassSettings? parameters,
  }) => InputGlassTheme(
    enabled: enabled ?? this.enabled,
    radius: radius ?? this.radius,
    parameters: parameters ?? this.parameters,
  );

  @override
  InputGlassTheme lerp(covariant InputGlassTheme? other, double t) =>
      other == null
      ? this
      : InputGlassTheme(
          enabled: t < 0.5 ? enabled : other.enabled,
          radius: radius + (other.radius - radius) * t,
          parameters: LiquidGlassSettings.lerp(parameters, other.parameters, t),
        );
}

/// 输入框共享的壁纸采样源。只采样壁纸层，路由内容永远不会进入自己的背景。
class InputGlassBackdropShell extends StatefulWidget {
  const InputGlassBackdropShell({
    required this.background,
    required this.child,
    this.followWallpaper = false,
    super.key,
  });
  final Widget background;
  final Widget child;
  final bool followWallpaper;

  @override
  State<InputGlassBackdropShell> createState() =>
      _InputGlassBackdropShellState();
}

class _InputGlassBackdropShellState extends State<InputGlassBackdropShell>
    with WidgetsBindingObserver {
  final _backdrop = _WallpaperGlassBackdrop();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_handleFocusChange);
  }

  @override
  void didChangeMetrics() => _backdrop.refreshGeometry();

  void _handleFocusChange() => _backdrop.refreshGeometry();

  @override
  void dispose() {
    FocusManager.instance.removeListener(_handleFocusChange);
    WidgetsBinding.instance.removeObserver(this);
    _backdrop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _backdrop.enabled =
        Theme.of(context).extension<InputGlassTheme>()?.enabled ?? false;
    return BackgroundReadabilityHost(
      background: widget.background,
      followWallpaper: widget.followWallpaper,
      onBackgroundPainted: _backdrop.painted,
      child: WallpaperRegion(
        child: NotificationListener<ScrollNotification>(
        onNotification: (_) {
          _backdrop.invalidateGeometry();
          return false;
        },
          child: KyantBackdropScope(controller: _backdrop, child: widget.child),
        ),
      ),
    );
  }
}

/// 复用宿主已有的绘制边界，避免再嵌套一层边界遮住壁纸重绘。
class _WallpaperGlassBackdrop extends ChangeNotifier implements KyantBackdrop {
  bool _enabled = false;
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (value && _boundary != null) painted(_boundary!);
  }

  bool _disposed = false, _scheduled = false;
  RenderRepaintBoundary? _boundary;
  @override
  ui.Image? image;
  @override
  Rect rect = Rect.zero;
  @override
  Matrix4 imageToGlobal = Matrix4.identity();
  @override
  int revision = 0;

  void painted(RenderRepaintBoundary boundary) {
    _boundary = boundary;
    _scheduleCapture();
  }

  void _scheduleCapture() {
    if (!enabled || _disposed || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final boundary = _boundary;
      if (_disposed ||
          !enabled ||
          boundary == null ||
          !boundary.attached ||
          boundary.size.isEmpty) {
        return;
      }
      try {
        final ratio = math.min(1.5, 1024 / boundary.size.width);
        final next = boundary.toImageSync(pixelRatio: ratio);
        final previous = image;
        image = next;
        rect = MatrixUtils.transformRect(
          boundary.getTransformTo(null),
          Offset.zero & boundary.size,
        );
        imageToGlobal = boundary.getTransformTo(null)
          ..scaleByDouble(1 / ratio, 1 / ratio, 1, 1);
        revision++;
        notifyListeners();
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => previous?.dispose(),
        );
      } catch (_) {
        // GPU 回读不可用时保留上一帧快照。
      }
    });
  }

  /// 强制触发一次几何重算，确保模态弹窗/底部抽屉滑动时玻璃折射实时跟随位置。
  void markNeedsGeometrySync() {
    if (!enabled || _disposed) return;
    if (image == null && _boundary != null) {
      _scheduleCapture();
    }
    notifyListeners();
  }

  void invalidateGeometry() {
    // 滚动改变的是使用方变换而非壁纸像素，只需重绘使用方；
    // 整窗 GPU 回读只在焦点、尺寸或背景变化时进行。
    if (enabled && !_disposed) notifyListeners();
  }

  /// 键盘和窗口尺寸变化会先移动玻璃目标，再触发壁纸边界重绘。
  /// 这里先立即失效，等新布局稳定后再重新截取。
  void refreshGeometry() {
    if (!enabled || _disposed) return;
    notifyListeners();
    _scheduleCapture();
  }

  @override
  void dispose() {
    _disposed = true;
    image?.dispose();
    image = null;
    super.dispose();
  }
}

/// 给输入框套一层液态玻璃；[InputGlassTheme.enabled] 为 false 时原样返回。
class LiquidGlassInput extends StatelessWidget {
  const LiquidGlassInput({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = theme.extension<InputGlassTheme>();
    if (settings?.enabled != true) return child;
    final dark = theme.brightness == Brightness.dark;
    final parameters = settings!.parameters.copyWith();
    final readability = WallpaperReadability.maybeOf(context);
    final followWallpaper = WallpaperReadability.isFollowingWallpaper(context);
    final baseOpacity = parameters.opacity(dark: dark);
    final minVeil = followWallpaper
        ? 0.0
        : (readability?.veilOpacityFor(theme.brightness) ?? 0.0);
    final opacity = math.max(baseOpacity, minVeil);
    final tint = (dark ? const Color(0xFF172028) : Colors.white).withValues(
      alpha: opacity,
    );
    final background = readability?.dominantColor ?? theme.colorScheme.surface;
    final lightText = followWallpaper
        ? BackgroundReadability.forColor(
                Color.alphaBlend(tint, background),
              ).foreground ==
              Colors.white
        : dark;
    final foreground = lightText
        ? const Color(0xFFF4F7F8)
        : const Color(0xFF172028);
    final radius = BorderRadius.circular(settings.radius);
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide.none,
    );
    final inputTheme = theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        onSurface: foreground,
        onSurfaceVariant: foreground,
      ),
      textTheme: theme.textTheme.apply(
        bodyColor: foreground,
        displayColor: foreground,
      ),
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: false,
        border: border,
        enabledBorder: border,
        // 焦点描边统一画在外层 KyantGlass 容器上，与玻璃边缘尺寸和圆角完全一致。
        focusedBorder: border,
        labelStyle: TextStyle(color: foreground, shadows: const []),
        floatingLabelStyle: TextStyle(color: foreground, shadows: const []),
        hintStyle: TextStyle(
          color: foreground.withValues(alpha: 0.7),
          shadows: const [],
        ),
        helperStyle: TextStyle(color: foreground, shadows: const []),
        prefixIconColor: foreground,
        suffixIconColor: foreground,
      ),
      textSelectionTheme: theme.textSelectionTheme.copyWith(
        cursorColor: foreground,
        selectionHandleColor: foreground,
        selectionColor: foreground.withValues(alpha: 0.2),
      ),
    );
    return _ModalRouteGlassSync(
      child: _GlassFocusFrame(
        radius: settings.radius,
        focusColor: theme.colorScheme.primary,
        child: KyantGlass(
          radius: settings.radius,
          blur: parameters.blur,
          refractionHeight: parameters.refractionHeight,
          refractionAmount: parameters.refractionAmount,
          dispersion: parameters.dispersion,
          highlight: parameters.highlight,
          pipeline: KyantGlass.supportsLiveRefraction
              ? KyantPipeline.composed
              : KyantPipeline.explicit,
          tint: tint,
          child: Theme(
            data: inputTheme,
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground, shadows: const []),
              // 浮动标签会超出输入框边框，这里保留内边距避免被玻璃裁切。
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 监听子树焦点变化，在玻璃容器外框上绘制与容器圆角/宽高严格一致的焦点线。
class _GlassFocusFrame extends StatefulWidget {
  const _GlassFocusFrame({
    required this.radius,
    required this.focusColor,
    required this.child,
  });

  final double radius;
  final Color focusColor;
  final Widget child;

  @override
  State<_GlassFocusFrame> createState() => _GlassFocusFrameState();
}

class _GlassFocusFrameState extends State<_GlassFocusFrame> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      skipTraversal: true,
      canRequestFocus: false,
      onFocusChange: (focused) {
        if (_focused != focused) setState(() => _focused = focused);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: _focused ? widget.focusColor : Colors.transparent,
            width: _focused ? 1.5 : 0,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

/// 监听所属路由的进入/退出动画，让模态弹窗与底部抽屉里的液态玻璃
/// 在滑动过程中逐帧同步几何位置并实时折射，避免先空后冻住。
class _ModalRouteGlassSync extends StatefulWidget {
  const _ModalRouteGlassSync({required this.child});

  final Widget child;

  @override
  State<_ModalRouteGlassSync> createState() => _ModalRouteGlassSyncState();
}

class _ModalRouteGlassSyncState extends State<_ModalRouteGlassSync> {
  Animation<double>? _routeAnimation;
  _WallpaperGlassBackdrop? _backdrop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextAnim = ModalRoute.of(context)?.animation;
    final scope = KyantBackdropScope.maybeOf(context);
    _backdrop = scope is _WallpaperGlassBackdrop ? scope : null;
    if (nextAnim != _routeAnimation) {
      _routeAnimation?.removeListener(_onRouteTick);
      _routeAnimation = nextAnim;
      _routeAnimation?.addListener(_onRouteTick);
    }
    _onRouteTick();
  }

  void _onRouteTick() {
    _backdrop?.markNeedsGeometrySync();
  }

  @override
  void dispose() {
    _routeAnimation?.removeListener(_onRouteTick);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 应用内通用的液态玻璃输入框。
///
/// 当主题开启「液态玻璃输入框」时，会自动套上 [LiquidGlassInput]；
/// 关闭时与普通 TextField 完全一致。
class GlassTextField extends StatelessWidget {
  const GlassTextField({
    super.key,
    this.controller,
    this.decoration,
    this.style,
    this.minLines,
    this.maxLines,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.autofocus = false,
    this.readOnly = false,
    this.inputFormatters,
    this.textAlignVertical,
  });

  final TextEditingController? controller;
  final InputDecoration? decoration;
  final TextStyle? style;
  final int? minLines;
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final bool autofocus;
  final bool readOnly;
  final List<TextInputFormatter>? inputFormatters;
  final TextAlignVertical? textAlignVertical;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassInput(
      child: TextField(
        controller: controller,
        decoration: decoration,
        style: style,
        minLines: minLines,
        maxLines: maxLines,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        enabled: enabled,
        autofocus: autofocus,
        readOnly: readOnly,
        inputFormatters: inputFormatters,
        textAlignVertical: textAlignVertical,
      ),
    );
  }
}