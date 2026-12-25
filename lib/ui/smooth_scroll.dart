import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_smooth_wheel_scroll/flutter_smooth_wheel_scroll.dart';

/// 在 Windows 上为子树提供统一的弹簧平滑滚轮滚动控制器。
///
/// 主导航页由 `MainShell` 注入；push 出去的二级页面（如覆写编辑页、设置子页等）
/// 可直接使用此组件获得一致的平滑滚动体验。
class SmoothScrollScope extends StatefulWidget {
  const SmoothScrollScope({
    required this.child,
    super.key,
  });

  final Widget child;

  @override
  State<SmoothScrollScope> createState() => _SmoothScrollScopeState();
}

class _SmoothScrollScopeState extends State<SmoothScrollScope> {
  late final SmoothScrollController? _controller = Platform.isWindows
      ? SmoothScrollController(
          motion: const WheelMotion.spring(
            duration: Duration(milliseconds: 320),
            bounce: 0,
          ),
        )
      : null;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    return PrimaryScrollController(
      controller: controller,
      automaticallyInheritForPlatforms: const {TargetPlatform.windows},
      child: widget.child,
    );
  }
}
