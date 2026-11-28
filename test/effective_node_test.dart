import 'package:flutter_test/flutter_test.dart';
import 'package:nier/core/effective_node.dart';
import 'package:nier/core/models.dart';

ProxyGroup makeGroup(String name, String type, {String now = '', List<ProxyNode> proxies = const []}) {
  return ProxyGroup(name: name, type: type, now: now, proxies: proxies);
}

ProxyRule makeMatchRule(String adapter) => ProxyRule(type: 'Match', payload: '', adapter: adapter);

ProxyRule makeDomainRule(String payload, String adapter) =>
    ProxyRule(type: 'DomainSuffix', payload: payload, adapter: adapter);

void main() {
  group('resolveEffectiveNode', () {
    test('全局模式解析 GLOBAL 链路到叶子节点', () {
      final groups = [
        makeGroup('GLOBAL', 'Selector', now: '自动选择', proxies: const [
          ProxyNode(name: '自动选择', type: 'URLTest', isGroup: true),
        ]),
        makeGroup('自动选择', 'URLTest', now: '台湾02家宽'),
        makeGroup('飞鸟云', 'Selector', now: '自动选择'),
      ];

      final effective = resolveEffectiveNode(
        groups: groups,
        rules: [makeDomainRule('google.com', '飞鸟云'), makeMatchRule('飞鸟云')],
        mode: ProxyMode.global,
      );

      expect(effective, isNotNull);
      expect(effective!.targetGroup, 'GLOBAL');
      expect(effective.leaf, '台湾02家宽');
      expect(effective.chain, ['GLOBAL', '自动选择', '台湾02家宽']);
      expect(effective.chainText, '台湾02家宽 → 自动选择 → GLOBAL');
    });

    test('规则模式使用最后一条 MATCH 规则的目标分组', () {
      final groups = [
        makeGroup('GLOBAL', 'Selector', now: 'DIRECT'),
        makeGroup('飞鸟云', 'Selector', now: '自动选择'),
        makeGroup('自动选择', 'URLTest', now: '台湾02家宽'),
      ];

      final effective = resolveEffectiveNode(
        groups: groups,
        rules: [
          makeDomainRule('google.com', '飞鸟云'),
          makeMatchRule('飞鸟云'),
        ],
        mode: ProxyMode.rule,
      );

      expect(effective, isNotNull);
      expect(effective!.targetGroup, '飞鸟云');
      expect(effective.leaf, '台湾02家宽');
      expect(effective.chainText, '台湾02家宽 → 自动选择 → 飞鸟云');
    });

    test('规则目标为 DIRECT 等内置策略时直接作为出口', () {
      final groups = [makeGroup('节点选择', 'Selector', now: '节点A')];
      final effective = resolveEffectiveNode(
        groups: groups,
        rules: [makeMatchRule('DIRECT')],
        mode: ProxyMode.rule,
      );
      expect(effective!.leaf, 'DIRECT');
      expect(effective.chain, ['DIRECT']);
    });

    test('直连模式没有代理出口', () {
      final effective = resolveEffectiveNode(
        groups: [makeGroup('GLOBAL', 'Selector', now: 'A')],
        rules: [makeMatchRule('A')],
        mode: ProxyMode.direct,
      );
      expect(effective, isNull);
    });

    test('没有 MATCH 规则时回退到第一个分组', () {
      final groups = [
        makeGroup('节点选择', 'Selector', now: 'A'),
        makeGroup('自动', 'URLTest', now: 'B'),
      ];
      final effective = resolveEffectiveNode(
        groups: groups,
        rules: [makeDomainRule('x.com', '自动')],
        mode: ProxyMode.rule,
      );
      expect(effective!.targetGroup, '节点选择');
      expect(effective.leaf, 'A');
    });

    test('分组为空选择或循环引用时不会死循环', () {
      final groups = [
        makeGroup('A', 'Selector', now: 'B'),
        makeGroup('B', 'Selector', now: 'A'),
      ];
      final effective = resolveEffectiveNode(
        groups: groups,
        rules: [makeMatchRule('A')],
        mode: ProxyMode.rule,
      );
      expect(effective, isNotNull);
      expect(effective!.chain, contains('A'));
      expect(effective.leaf, isNotEmpty);
    });

    test('显式 target 优先于规则推断', () {
      final groups = [makeGroup('GLOBAL', 'Selector', now: 'C'), makeGroup('X', 'Selector', now: 'D')];
      final effective = resolveEffectiveNode(
        groups: groups,
        rules: [makeMatchRule('X')],
        mode: ProxyMode.rule,
        explicitTarget: 'GLOBAL',
      );
      expect(effective!.targetGroup, 'GLOBAL');
      expect(effective.leaf, 'C');
    });
  });
}
