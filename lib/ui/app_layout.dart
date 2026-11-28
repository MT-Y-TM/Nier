import 'package:flutter/widgets.dart';

/// 全局页面布局约定。
///
/// 内容宽度使用屏幕宽度的比例计算（不写死像素），保证不同屏幕上观感一致：
/// 页面左右留白 = (1 - [contentWidthFactor]) / 2 * 屏幕宽度。
abstract final class AppLayout {
  /// 标准内容宽度占屏幕宽度的比例。
  ///
  /// 该比例与「应用更新」页卡片的宽度一致，避免其它页面内容过窄导致频繁换行。
  static const double contentWidthFactor = 0.976;

  /// 页面左右内容留白（按屏幕宽度比例计算）。
  static double horizontalInset(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return width * (1 - contentWidthFactor) / 2;
  }

  /// 标准页面内边距。
  static EdgeInsets pagePadding(
    BuildContext context, {
    double top = 16,
    double bottom = 24,
  }) {
    final inset = horizontalInset(context);
    return EdgeInsets.fromLTRB(inset, top, inset, bottom);
  }
}
