import 'package:flutter_test/flutter_test.dart';
import 'package:nier/core/models.dart';
import 'package:nier/services/auto_select.dart';
import 'package:nier/services/clash_rule_format.dart';
import 'package:nier/services/rule_validator.dart';

void main() {
  const expected = [
    'DOMAIN-SUFFIX,github.com/rust-lang,DIRECT',
    'DOMAIN-SUFFIX,mirrors.cloud.tencent.com,DIRECT',
  ];

  group('ClashRuleFormatter.parse', () {
    test('Clash Party 带引号完整块', () {
      const text = "rules:\n  - 'DOMAIN-SUFFIX,github.com/rust-lang,DIRECT'\n"
          "  - 'DOMAIN-SUFFIX,mirrors.cloud.tencent.com,DIRECT'\n";
      expect(ClashRuleFormatter.parse(text), expected);
    });

    test('Clash Verge 无引号完整块', () {
      const text = 'rules:\n   - DOMAIN-KEYWORD,ai.beimo.cc,DIRECT\n'
          '   - DOMAIN-SUFFIX,deepseek.com,DIRECT\n';
      expect(ClashRuleFormatter.parse(text), [
        'DOMAIN-KEYWORD,ai.beimo.cc,DIRECT',
        'DOMAIN-SUFFIX,deepseek.com,DIRECT',
      ]);
    });

    test('只有规则行（无 rules 头、CRLF、双引号、行尾注释）', () {
      const text = "- \"DOMAIN,a.com,DIRECT\"\r\n\r\n  - MATCH,DIRECT # 兜底\r\n# 注释\r\nGEOIP,CN,DIRECT\r\n";
      expect(ClashRuleFormatter.parse(text), [
        'DOMAIN,a.com,DIRECT',
        'MATCH,DIRECT',
        '# 注释',
        'GEOIP,CN,DIRECT',
      ]);
    });

    test('完整配置里只取 rules 块', () {
      const text = 'mixed-port: 7890\nrules:\n  - DOMAIN,a.com,DIRECT\nproxies:\n  - name: x\n';
      expect(ClashRuleFormatter.parse(text), ['DOMAIN,a.com,DIRECT']);
    });
  });

  group('ClashRuleFormatter.format', () {
    test('Party：单引号 + 2 空格', () {
      expect(
        ClashRuleFormatter.format(expected, ClashRuleFormat.party),
        "rules:\n  - 'DOMAIN-SUFFIX,github.com/rust-lang,DIRECT'\n"
        "  - 'DOMAIN-SUFFIX,mirrors.cloud.tencent.com,DIRECT'\n",
      );
    });

    test('Verge：无引号 + 3 空格', () {
      expect(
        ClashRuleFormatter.format(expected, ClashRuleFormat.verge),
        'rules:\n   - DOMAIN-SUFFIX,github.com/rust-lang,DIRECT\n'
        '   - DOMAIN-SUFFIX,mirrors.cloud.tencent.com,DIRECT\n',
      );
    });

    test('导入导出往返一致', () {
      for (final format in ClashRuleFormat.values) {
        final out = ClashRuleFormatter.format(expected, format);
        expect(ClashRuleFormatter.parse(out), expected);
      }
    });

    test('导入的样例规则可通过校验', () {
      for (final rule in expected) {
        expect(RuleValidator.errorFor(rule), isNull);
      }
    });
  });

  group('自动选择最低延迟节点', () {
    ProxyNode node(String name, int delay) => ProxyNode(name: name, type: 'ss', delay: delay);

    test('选延迟最低的有效节点，跳过超时/未测速/内置/嵌套组', () {
      final auto = ProxyGroup(name: '自动', type: 'urltest');
      final group = ProxyGroup(
        name: '节点选择',
        type: 'Selector',
        now: 'a',
        proxies: [
          node('a', 300),
          node('b', 80),
          node('c', 65535),
          node('d', 0),
          node('DIRECT', 1),
          node('自动', 5),
        ],
      );
      final plan = planLowestDelaySelections([group, auto]);
      expect(plan, {'节点选择': 'b'});
    });

    test('已是最优或全部超时则不切换', () {
      final best = ProxyGroup(name: 'g', type: 'selector', now: 'b', proxies: [node('b', 10)]);
      final dead = ProxyGroup(name: 'h', type: 'selector', now: 'x', proxies: [node('x', 65535)]);
      expect(planLowestDelaySelections([best, dead]), isEmpty);
    });
  });
}
