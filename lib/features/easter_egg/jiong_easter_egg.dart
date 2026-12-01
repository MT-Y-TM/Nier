import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'easter_egg.dart';

/// 彩蛋实现：连续点击关于页 App Logo 14 下触发巨大的「囧」+「啊啊啊啊啊！！！」
/// 分阶段震动弹窗，并伴随同步节奏的手机震动反馈。
class JiongEasterEgg extends EasterEgg {
  const JiongEasterEgg({
    this.requiredTaps = 14,
    this.resetWindow = const Duration(milliseconds: 2500),
  });

  final int requiredTaps;
  final Duration resetWindow;

  @override
  String get id => 'jiong_v1';

  @override
  String get slot => EasterEggRegistry.slotAboutLogo;

  @override
  Widget wrapTrigger(BuildContext context, Widget child) {
    return _MultiTapTrigger(
      requiredTaps: requiredTaps,
      resetWindow: resetWindow,
      onTriggered: () => trigger(context),
      child: child,
    );
  }

  @override
  Future<void> trigger(BuildContext context) async {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => const _ShakingJiongDialog(),
    );
  }
}

class _MultiTapTrigger extends StatefulWidget {
  const _MultiTapTrigger({
    required this.requiredTaps,
    required this.resetWindow,
    required this.onTriggered,
    required this.child,
  });

  final int requiredTaps;
  final Duration resetWindow;
  final VoidCallback onTriggered;
  final Widget child;

  @override
  State<_MultiTapTrigger> createState() => _MultiTapTriggerState();
}

class _MultiTapTriggerState extends State<_MultiTapTrigger> {
  int _count = 0;
  DateTime? _lastTap;

  void _onTap() {
    final now = DateTime.now();
    if (_lastTap == null || now.difference(_lastTap!) > widget.resetWindow) {
      _count = 1;
    } else {
      _count++;
    }
    _lastTap = now;
    if (_count >= widget.requiredTaps) {
      _count = 0;
      _lastTap = null;
      widget.onTriggered();
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      child: widget.child,
    );
  }
}

class _ShakingJiongDialog extends StatefulWidget {
  const _ShakingJiongDialog();

  @override
  State<_ShakingJiongDialog> createState() => _ShakingJiongDialogState();
}

class _ShakingJiongDialogState extends State<_ShakingJiongDialog>
    with SingleTickerProviderStateMixin {
  static const double _totalSeconds = 10.5;
  late final AnimationController _controller;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 10500),
    )..forward();
    unawaited(_runVibrationTimeline());
  }

  /// 手机震动时间轴（与弹窗抖动完全同步，关闭弹窗时立即停止）：
  /// - 0.0s：轻微震动一次
  /// - 0.5s：轻微震动一次
  /// - 1.0s ~ 5.0s：中等持续震动
  /// - 5.5s ~ 10.5s：最大程度持续震动
  Future<void> _runVibrationTimeline() async {
    Future<bool> waitMs(int ms) async {
      await Future<void>.delayed(Duration(milliseconds: ms));
      return !_disposed && mounted;
    }

    // 0.0s 轻微震动一次
    if (_disposed || !mounted) return;
    await HapticFeedback.lightImpact();

    // 0.5s 轻微震动一次
    if (!await waitMs(500)) return;
    await HapticFeedback.lightImpact();

    // 1.0s ~ 5.0s 中等持续震动（4 秒）
    if (!await waitMs(500)) return;
    final mediumEnd = DateTime.now().add(const Duration(seconds: 4));
    while (!_disposed && mounted && DateTime.now().isBefore(mediumEnd)) {
      await HapticFeedback.mediumImpact();
      if (!await waitMs(140)) return;
    }

    // 5.0s ~ 5.5s 停顿蓄力
    if (!await waitMs(500)) return;

    // 5.5s ~ 10.5s 最大程度持续震动（5 秒）
    final maxEnd = DateTime.now().add(const Duration(seconds: 5));
    while (!_disposed && mounted && DateTime.now().isBefore(maxEnd)) {
      await HapticFeedback.heavyImpact();
      await HapticFeedback.vibrate();
      if (!await waitMs(90)) return;
    }
  }

  /// 根据当前时间（秒）计算弹窗抖动偏移量。
  static Offset _shakeOffset(double sec) {
    // 0.0s ~ 0.18s：轻微震动一次
    if (sec >= 0.0 && sec < 0.18) {
      final p = sec / 0.18;
      final decay = 1.0 - p;
      return Offset(
        math.sin(p * math.pi * 4) * 5 * decay,
        math.cos(p * math.pi * 3) * 2.5 * decay,
      );
    }
    // 0.5s ~ 0.68s：轻微震动一次
    if (sec >= 0.5 && sec < 0.68) {
      final p = (sec - 0.5) / 0.18;
      final decay = 1.0 - p;
      return Offset(
        math.sin(p * math.pi * 4) * 5 * decay,
        math.cos(p * math.pi * 3) * 2.5 * decay,
      );
    }
    // 1.0s ~ 5.0s：中等持续震动
    if (sec >= 1.0 && sec < 5.0) {
      final local = sec - 1.0;
      return Offset(
        math.sin(local * math.pi * 22) * 10,
        math.cos(local * math.pi * 19) * 5,
      );
    }
    // 5.5s ~ 10.5s：最大程度持续震动
    if (sec >= 5.5 && sec <= 10.5) {
      final local = sec - 5.5;
      return Offset(
        math.sin(local * math.pi * 38) * 22,
        math.cos(local * math.pi * 33) * 12,
      );
    }
    return Offset.zero;
  }

  @override
  void dispose() {
    _disposed = true;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final offset = _shakeOffset(_controller.value * _totalSeconds);
        return Transform.translate(offset: offset, child: child);
      },
      child: AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '囧',
              style: theme.textTheme.displayLarge?.copyWith(
                fontSize: 120,
                fontWeight: FontWeight.w900,
                height: 1.05,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '啊啊啊啊啊！！！',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}
