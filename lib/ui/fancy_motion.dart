import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ui_motion_settings.dart';

/// Material 3 Expressive 弹簧物理参数与果冻动效常量。
///
/// 当前项目锁定的 `material_ui 1.14.0` 尚未包含 PR #13338 合入主干的
/// 官方弹簧常量，这里先按 M3E 官方物理参数定义，后续升级后可直接替换。
class JellyMotion {
  JellyMotion._();

  /// M3E Expressive Default Spatial（阻尼比 ≈ 0.8，轻微过冲后回弹）。
  static const SpringDescription defaultSpatial = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 31.19,
  );

  /// 更 Q 弹的果冻弹簧（阻尼比 ≈ 0.62，适合按压回弹、弹窗浮现、选中反馈）。
  static const SpringDescription bouncySpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 24.0,
  );

  /// 临界阻尼弹簧（无过冲，适合透明度/颜色等非空间属性）。
  static const SpringDescription effectsSpring = SpringDescription(
    mass: 1,
    stiffness: 380,
    damping: 39.0,
  );

  /// 通用空间弹簧曲线（用于 `AnimatedSize` / `AnimatedRotation` / 转场）。
  /// 使用足够长的物理采样窗口避免末端 t=1 处产生突跳（顿挫）。
  static const Curve spatialCurve = SpringCurve(
    defaultSpatial,
    durationSeconds: 0.75,
  );

  /// 果冻回弹弹簧曲线（用于弹窗/按压等需要明显 Q 弹感的场景）。
  static const Curve bouncyCurve = SpringCurve(
    bouncySpring,
    durationSeconds: 0.85,
  );

  /// 无过冲效果曲线（用于淡入/淡出/颜色过渡）。
  static const Curve effectsCurve = SpringCurve(
    effectsSpring,
    durationSeconds: 0.6,
  );

  static const Duration spatialDuration = Duration(milliseconds: 300);
  static const Duration tabDuration = Duration(milliseconds: 260);
  static const Duration dialogDuration = Duration(milliseconds: 340);
  static const Duration expandDuration = Duration(milliseconds: 320);
}

/// 将 [SpringDescription] 封装为 [Curve]，供任意隐式动画或 `CurvedAnimation` 使用。
///
/// 通过足够长的物理采样窗口并在末端 5% 平滑收敛到 `1.0`，避免 `t == 1.0` 时突然跳变产生顿挫。
class SpringCurve extends Curve {
  const SpringCurve(this.description, {this.durationSeconds = 0.75});

  final SpringDescription description;
  final double durationSeconds;

  @override
  double transformInternal(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    final simulation = SpringSimulation(description, 0, 1, 0);
    final raw = simulation.x(t * durationSeconds);
    if (t > 0.92) {
      final settle = (t - 0.92) / 0.08;
      return raw + (1.0 - raw) * settle;
    }
    return raw;
  }
}

/// 参考 FlClash + M3E Default Spatial 的页面转场：弹簧上滑 + 缩放 + 平滑淡入。
///
/// 仅在「更好看的动画！」开启时由 theme 使用；关闭时仍走原来的
/// Windows immediate / Android fade forwards 转场。
class FancyPageTransitionsBuilder extends PageTransitionsBuilder {
  const FancyPageTransitionsBuilder();

  /// 透明页面背景下不能保留旧页面内容：push 时立即隐藏旧页面，
  /// 新页面直接淡入壁纸；pop 时下层页面保持可见，避免回退时闪空。
  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      (
        BuildContext context,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
        bool allowSnapshotting,
        Widget? child,
      ) {
        if (child == null) return const SizedBox.shrink();
        if (secondaryAnimation.status == AnimationStatus.forward) {
          return Offstage(offstage: true, child: child);
        }
        return child;
      };

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (secondaryAnimation.status == AnimationStatus.forward) {
      return Offstage(offstage: true, child: child);
    }
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      return child;
    }
    final spatial = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final fade = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 0, end: 1).animate(fade),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.03),
          end: Offset.zero,
        ).animate(spatial),
        child: child,
      ),
    );
  }
}

/// 通知子树当前 Tab 被重新激活的计数，供 [FancyReveal] 在每次切回页面时重播入场动画。
class TabVisitScope extends InheritedWidget {
  const TabVisitScope({
    required this.visitCount,
    required super.child,
    super.key,
  });

  final int visitCount;

  static int? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabVisitScope>()?.visitCount;

  @override
  bool updateShouldNotify(TabVisitScope oldWidget) =>
      oldWidget.visitCount != visitCount;
}

/// 页面卡片依次淡入并带果冻弹簧上浮，模仿 FlClash + M3E 的列表入场动效。
class FancyReveal extends ConsumerStatefulWidget {
  const FancyReveal({
    required this.child,
    this.index = 0,
    super.key,
  });

  final Widget child;
  final int index;

  @override
  ConsumerState<FancyReveal> createState() => _FancyRevealState();
}

class _FancyRevealState extends ConsumerState<FancyReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: JellyMotion.spatialDuration,
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<double> _spatial = CurvedAnimation(
    parent: _controller,
    curve: JellyMotion.spatialCurve,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.05),
    end: Offset.zero,
  ).animate(_spatial);

  int? _lastVisitCount;
  int _playGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _play());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visit = TabVisitScope.maybeOf(context);
    if (visit != null && visit != _lastVisitCount) {
      final isRevisit = _lastVisitCount != null;
      _lastVisitCount = visit;
      if (isRevisit) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _play());
      }
    }
  }

  Future<void> _play() async {
    if (!mounted) return;
    if (!ref.read(fancyAnimationsProvider)) return;
    final gen = ++_playGeneration;
    _controller.stop();
    _controller.value = 0;
    final delayMs = (45 * widget.index).clamp(0, 360);
    if (delayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    if (!mounted || gen != _playGeneration || !ref.read(fancyAnimationsProvider)) {
      return;
    }
    await _controller.forward().orCancel.catchError((_) {});
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(fancyAnimationsProvider, (previous, next) {
      if (next) {
        _play();
      } else {
        _controller.stop();
        _controller.value = 0;
      }
    });
    final fancy = ref.watch(fancyAnimationsProvider);
    if (!fancy || (MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
      return widget.child;
    }
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}

/// 果冻按压回弹容器：按下轻缩蓄力，松手用无界弹簧模拟回弹（Q 弹手感）。
///
/// 不拦截子组件的点击事件（使用 [Listener]），可直接包在按钮、卡片或 [InkWell] 外层。
class JellyTap extends ConsumerStatefulWidget {
  const JellyTap({
    required this.child,
    this.pressedScale = 0.95,
    this.spring = JellyMotion.bouncySpring,
    super.key,
  });

  final Widget child;
  final double pressedScale;
  final SpringDescription spring;

  @override
  ConsumerState<JellyTap> createState() => _JellyTapState();
}

class _JellyTapState extends ConsumerState<JellyTap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController.unbounded(
    vsync: this,
    value: 1.0,
  );

  bool get _enabled =>
      ref.read(fancyAnimationsProvider) &&
      !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);

  void _onDown(PointerDownEvent _) {
    if (!_enabled) return;
    _controller.animateTo(
      widget.pressedScale,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
    );
  }

  void _release() {
    if (!_enabled) {
      _controller.value = 1.0;
      return;
    }
    final simulation = SpringSimulation(
      widget.spring,
      _controller.value,
      1.0,
      0.0,
    );
    _controller.animateWith(simulation);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fancy = ref.watch(fancyAnimationsProvider);
    if (!fancy || (MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (_, child) => Transform.scale(
          scale: _controller.value,
          child: child,
        ),
      ),
    );
  }
}

/// 桌面端 Tab 切换果冻过渡：激活时淡入 + 轻微上浮 + 弹簧缩放，
/// 非激活时通过 [Offstage] + [TickerMode] 保留页面状态且不消耗帧资源。
class JellyTabTransition extends ConsumerStatefulWidget {
  const JellyTabTransition({
    required this.active,
    required this.child,
    super.key,
  });

  final bool active;
  final Widget child;

  @override
  ConsumerState<JellyTabTransition> createState() => _JellyTabTransitionState();
}

class _JellyTabTransitionState extends ConsumerState<JellyTabTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: JellyMotion.tabDuration,
    value: widget.active ? 1.0 : 0.0,
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<double> _spatial = CurvedAnimation(
    parent: _controller,
    curve: JellyMotion.spatialCurve,
  );

  @override
  void didUpdateWidget(covariant JellyTabTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    final fancy = ref.read(fancyAnimationsProvider) &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    if (!fancy) {
      _controller.value = widget.active ? 1.0 : 0.0;
      return;
    }
    if (widget.active) {
      _controller.forward(from: 0.0);
    } else {
      _controller.value = 0.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fancy = ref.watch(fancyAnimationsProvider) &&
        !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);
    return Offstage(
      offstage: !widget.active,
      child: TickerMode(
        enabled: widget.active,
        child: !fancy
            ? widget.child
            : FadeTransition(
                opacity: _fade,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.02),
                    end: Offset.zero,
                  ).animate(_spatial),
                  child: widget.child,
                ),
              ),
      ),
    );
  }
}

/// 果冻弹出对话框：参考 GlassDialog 的 rise 动效，遮罩渐暗，弹窗从中间略微放大过冲后落稳。
///
/// 「更好看的动画！」关闭或系统禁用动画时自动回退到标准 [showDialog]。
Future<T?> showJellyDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color barrierColor = Colors.black54,
  String? barrierLabel,
  bool useRootNavigator = true,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  final fancy = container.read(fancyAnimationsProvider);
  final reduced = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  if (!fancy || reduced) {
    return showDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      useRootNavigator: useRootNavigator,
    );
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    useRootNavigator: useRootNavigator,
    transitionDuration: JellyMotion.dialogDuration,
    pageBuilder: (dialogContext, _, _) => builder(dialogContext),
    transitionBuilder: (dialogContext, animation, _, child) {
      final spring = CurvedAnimation(
        parent: animation,
        curve: JellyMotion.bouncyCurve,
        reverseCurve: Curves.easeInCubic,
      );
      final fade = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.88, end: 1.0).animate(spring),
          child: child,
        ),
      );
    },
  );
}
