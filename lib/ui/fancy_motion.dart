import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ui_motion_settings.dart';

/// 参考 FlClash 的页面转场：淡入 + 轻微上滑 + 轻微缩放。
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
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 0, end: 1).animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.035),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.985, end: 1).animate(curved),
          child: child,
        ),
      ),
    );
  }
}

/// 页面卡片依次淡入并上浮，模仿 FlClash 的列表入场动效。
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
    duration: const Duration(milliseconds: 460),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.06),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _play());
  }

  Future<void> _play() async {
    if (!mounted) return;
    if (!ref.read(fancyAnimationsProvider)) return;
    _controller.value = 0;
    await Future<void>.delayed(Duration(milliseconds: 45 * widget.index));
    if (!mounted || !ref.read(fancyAnimationsProvider)) return;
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
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}
