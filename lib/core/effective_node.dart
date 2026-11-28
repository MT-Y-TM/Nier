import 'models.dart';

/// 当前实际生效的出口节点信息。
class EffectiveNode {
  /// 最终出口（可能是真实节点，也可能是 DIRECT / REJECT 这类内置策略）。
  final String leaf;

  /// 规则的最终目标分组（规则模式为 MATCH 规则指向的分组，全局模式为 GLOBAL）。
  final String targetGroup;

  /// 从目标分组一路解析到出口的链路，例如 [飞鸟云, 自动选择, 台湾02家宽]。
  final List<String> chain;

  /// 出口节点最近一次延迟（毫秒）；无法获取时为 null。
  final int? delay;

  const EffectiveNode({
    required this.leaf,
    required this.targetGroup,
    required this.chain,
    this.delay,
  });

  /// 从出口到分组的展示串，例如 “台湾02家宽 → 自动选择 → 飞鸟云”。
  String get chainText => chain.reversed.join(' → ');

  bool get hasChain => chain.length > 1;

  /// 出口延迟的展示文本：（123ms）/（超时）/（—）。
  String get delayText {
    final value = delay;
    if (value == null || value <= 0) return '（—）';
    if (value >= 65535) return '（超时）';
    return '（${value}ms）';
  }
}

/// 在分组列表中查找节点名对应的延迟（取第一个匹配项）。
int? findNodeDelay(List<ProxyGroup> groups, String name) {
  for (final group in groups) {
    for (final node in group.proxies) {
      if (node.name == name) return node.delay;
    }
  }
  return null;
}

/// 推断当前模式下的实际出口节点。
///
/// - 全局模式：所有流量走 `GLOBAL` 分组，跟随其当前选择；
/// - 规则模式：mihomo 按顺序匹配规则，最后一条 `MATCH` 规则决定兜底走向；
///   规则目标可能是分组，分组又被设置为另一个分组，因此需要逐层解析到叶子节点；
/// - 直连模式：没有代理节点，返回 null。
EffectiveNode? resolveEffectiveNode({
  required List<ProxyGroup> groups,
  required List<ProxyRule> rules,
  required ProxyMode mode,
  String? explicitTarget,
}) {
  String? target = explicitTarget;

  if (target == null || target.isEmpty) {
    if (mode == ProxyMode.global) {
      target = 'GLOBAL';
    } else if (mode == ProxyMode.rule) {
      for (final rule in rules.reversed) {
        if (rule.isMatch && rule.adapter.isNotEmpty) {
          target = rule.adapter;
          break;
        }
      }
      if (target == null || target.isEmpty) {
        target = groups.isEmpty ? null : groups.first.name;
      }
    } else {
      return null;
    }
  }

  if (target == null || target.isEmpty) return null;

  final byName = {for (final group in groups) group.name: group};
  final chain = <String>[];
  var current = target;

  for (var depth = 0; depth < 12; depth++) {
    final group = byName[current];
    if (group == null) {
      chain.add(current);
      return EffectiveNode(
        leaf: current,
        targetGroup: target,
        chain: chain,
        delay: findNodeDelay(groups, current),
      );
    }
    chain.add(current);
    final next = group.now.trim();
    if (next.isEmpty || next == current) break;
    current = next;
  }

  // 空选择或循环引用：退化为链路中最深的一层作为出口。
  final leaf = chain.length > 1 ? chain.last : target;
  return EffectiveNode(
    leaf: leaf,
    targetGroup: target,
    chain: chain,
    delay: findNodeDelay(groups, leaf),
  );
}
