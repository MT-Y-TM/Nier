import 'package:flutter/material.dart';

import 'jiong_easter_egg.dart';

/// 可插拔、可替换的彩蛋接口。
///
/// 每个版本只需替换 [EasterEggRegistry.eggs] 中的实现，即可自由更改：
/// - 挂载位置（[slot]，如 `about_logo`）
/// - 触发方式（[wrapTrigger]，连点、长按、手势等）
/// - 弹窗表现与内容（[trigger]）
abstract class EasterEgg {
  const EasterEgg();

  /// 唯一标识，便于测试与版本区分。
  String get id;

  /// 挂载槽位名称，例如 `about_logo`。
  String get slot;

  /// 为目标组件包裹触发逻辑。
  Widget wrapTrigger(BuildContext context, Widget child);

  /// 执行彩蛋效果（弹窗、动画、震动等）。
  Future<void> trigger(BuildContext context);
}

/// 彩蛋注册表：集中管理当前版本启用的彩蛋，支持按槽位查找与测试期替换。
class EasterEggRegistry {
  EasterEggRegistry._();

  static const String slotAboutLogo = 'about_logo';

  static List<EasterEgg> _eggs = const [
    JiongEasterEgg(),
  ];

  static List<EasterEgg> get eggs => List.unmodifiable(_eggs);

  /// 替换当前启用的彩蛋列表（便于后续版本切换或单元测试注入）。
  static void registerAll(List<EasterEgg> eggs) {
    _eggs = List.unmodifiable(eggs);
  }

  /// 恢复默认彩蛋配置。
  static void reset() {
    _eggs = const [JiongEasterEgg()];
  }

  static EasterEgg? forSlot(String slot) {
    for (final egg in _eggs) {
      if (egg.slot == slot) return egg;
    }
    return null;
  }
}

/// 彩蛋挂载槽位：若当前槽位注册了彩蛋则自动包裹触发器，否则原样渲染 [child]。
class EasterEggSlot extends StatelessWidget {
  const EasterEggSlot({
    super.key,
    required this.slot,
    required this.child,
  });

  final String slot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final egg = EasterEggRegistry.forSlot(slot);
    if (egg == null) return child;
    return egg.wrapTrigger(context, child);
  }
}
