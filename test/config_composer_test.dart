import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/config_composer.dart';
import 'package:nier/services/routing_templates.dart';
import 'package:yaml/yaml.dart';

void main() {
  Map<String, dynamic> baseConfig() => toPlainMap(loadYaml('''
mixed-port: 7890
mode: rule
log-level: info
dns:
  enable: true
  ipv6: false
  nameserver:
    - 223.5.5.5
    - 119.29.29.29
tun:
  enable: false
  mtu: 1500
proxies:
  - name: A
    type: socks5
    server: 127.0.0.1
    port: 1080
proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - A
      - DIRECT
  - name: 自动选择
    type: url-test
    proxies:
      - A
rules:
  - DOMAIN-SUFFIX,google.com,节点选择
  - MATCH,节点选择
''') as Map);

  group('OverrideConfig 解析', () {
    test('解析完整覆写结构', () {
      final override = OverrideConfig.fromYaml('''
dns:
  nameserver:
    - 8.8.8.8
tun:
  mtu: 9000
general:
  log-level: debug
rules:
  prepend:
    - DOMAIN-SUFFIX,ads.example,REJECT
  append:
    - MATCH,节点选择
  remove:
    - MATCH,节点选择
proxy-groups:
  - name: 节点选择
    proxies: [A]
proxy-groups-remove:
  - 自动选择
custom:
  sniffer:
    enable: true
''');
      expect(override.dns['nameserver'], ['8.8.8.8']);
      expect(override.tun['mtu'], 9000);
      expect(override.general['log-level'], 'debug');
      expect(override.rulesPrepend, hasLength(1));
      expect(override.rulesRemove, ['MATCH,节点选择']);
      expect(override.proxyGroups, hasLength(1));
      expect(override.proxyGroupsRemove, ['自动选择']);
      expect(override.custom['sniffer'], isA<Map>());
      expect(override.isEmpty, isFalse);
    });

    test('rules 列表简写等价于 append', () {
      final override = OverrideConfig.fromYaml('rules:\n  - MATCH,DIRECT\n');
      expect(override.rulesAppend, ['MATCH,DIRECT']);
      expect(override.rulesPrepend, isEmpty);
    });

    test('拒绝未知字段', () {
      expect(
        () => OverrideConfig.fromYaml('unknown-key: 1\n'),
        throwsA(isA<FormatException>()),
      );
    });

    test('拒绝在 general 中覆写保留字段', () {
      expect(
        () => OverrideConfig.fromYaml('general:\n  rules: []\n'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => OverrideConfig.fromYaml('custom:\n  proxies: []\n'),
        throwsA(isA<FormatException>()),
      );
    });

    test('拒绝缺少 name 的代理组', () {
      expect(
        () => OverrideConfig.fromYaml('proxy-groups:\n  - type: select\n'),
        throwsA(isA<FormatException>()),
      );
    });

    test('空覆写', () {
      expect(OverrideConfig.fromYaml(null).isEmpty, isTrue);
      expect(OverrideConfig.fromYaml('').isEmpty, isTrue);
      expect(OverrideConfig.fromYaml('{}').isEmpty, isTrue);
    });
  });

  group('ConfigComposer 合并', () {
    test('未覆写时保持原始结构', () {
      final base = baseConfig();
      final composed = ConfigComposer.compose(base, OverrideConfig.empty);
      expect(composed, equals(base));
    });

    test('dns 段深合并：Map 递归合并、列表整体替换', () {
      final base = baseConfig();
      final override = OverrideConfig.fromYaml('''
dns:
  ipv6: true
  nameserver: [1.1.1.1]
''');
      final composed = ConfigComposer.compose(base, override);
      final dns = composed['dns'] as Map;
      expect(dns['enable'], isTrue, reason: '未覆写的字段应保留');
      expect(dns['ipv6'], isTrue);
      expect(dns['nameserver'], ['1.1.1.1'], reason: '列表按整体替换');
    });

    test('tun 深合并不破坏其它字段', () {
      final base = baseConfig();
      final composed = ConfigComposer.compose(
        base,
        OverrideConfig.fromYaml('tun:\n  mtu: 9000\n'),
      );
      final tun = composed['tun'] as Map;
      expect(tun['mtu'], 9000);
      expect(tun.containsKey('enable'), isTrue);
    });

    test('general 覆盖顶层键', () {
      final composed = ConfigComposer.compose(
        baseConfig(),
        OverrideConfig.fromYaml('general:\n  log-level: debug\n'),
      );
      expect(composed['log-level'], 'debug');
      expect(composed['mixed-port'], 7890);
    });

    test('rules 删除 + 前置 + 追加，覆写优先于订阅规则', () {
      final override = OverrideConfig.fromYaml('''
rules:
  prepend:
    - DOMAIN-SUFFIX,ads.example,REJECT
  remove:
    - MATCH,节点选择
  append:
    - MATCH,DIRECT
''');
      final composed = ConfigComposer.compose(baseConfig(), override);
      expect(composed['rules'], [
        'DOMAIN-SUFFIX,ads.example,REJECT',
        'MATCH,DIRECT',
        'DOMAIN-SUFFIX,google.com,节点选择',
      ]);
    });

    test('分流模板规则优先于前置/追加与订阅规则', () {
      const template = RoutingTemplate(
        id: 't1',
        name: '模板直连',
        apps: ['com.example.app'],
        domains: ['example.com'],
        targets: ['DIRECT'],
      );
      final override = OverrideConfig(
        rulesPrepend: const ['DOMAIN-SUFFIX,prepend.example,REJECT'],
        rulesAppend: const ['DOMAIN-SUFFIX,append.example,REJECT'],
        routingTemplates: const [template],
      );
      final composed = ConfigComposer.compose(baseConfig(), override);
      expect(composed['rules'], [
        'PROCESS-NAME,com.example.app,DIRECT',
        'DOMAIN-SUFFIX,example.com,DIRECT',
        'DOMAIN-SUFFIX,prepend.example,REJECT',
        'DOMAIN-SUFFIX,append.example,REJECT',
        'DOMAIN-SUFFIX,google.com,节点选择',
        'MATCH,节点选择',
      ]);
    });

    test('proxy-groups 按 name 合并、新增、删除', () {
      final override = OverrideConfig.fromYaml('''
proxy-groups:
  - name: 节点选择
    proxies: [DIRECT]
  - name: 新组
    type: select
    proxies: [A]
proxy-groups-remove:
  - 自动选择
''');
      final composed = ConfigComposer.compose(baseConfig(), override);
      final groups = (composed['proxy-groups'] as List).cast<Map>();
      expect(groups.map((g) => g['name']), ['节点选择', '新组']);
      final selector = groups.first;
      expect(selector['type'], 'select', reason: '同名组未覆写的字段应保留');
      expect(selector['proxies'], ['DIRECT']);
    });

    test('custom 合并任意顶层字段', () {
      final composed = ConfigComposer.compose(
        baseConfig(),
        OverrideConfig.fromYaml('custom:\n  sniffer:\n    enable: true\n'),
      );
      expect((composed['sniffer'] as Map)['enable'], isTrue);
      expect(composed['proxies'], isNotNull, reason: '原始 proxies 不受影响');
    });

    test('不修改原始 base 配置', () {
      final base = baseConfig();
      ConfigComposer.compose(
        base,
        OverrideConfig.fromYaml('dns:\n  ipv6: true\n'),
      );
      expect((base['dns'] as Map)['ipv6'], isFalse);
    });
  });

  group('YamlWriter', () {
    test('输出可被再次解析且结构一致', () {
      final base = baseConfig();
      final override = OverrideConfig.fromYaml('''
dns:
  nameserver: [8.8.8.8, "1.1.1.1"]
general:
  log-level: debug
rules:
  append:
    - "DOMAIN-KEYWORD,foo:bar,节点选择"
custom:
  sniffer:
    enable: true
    force-dns-mapping: false
''');
      final composed = ConfigComposer.compose(base, override);
      final yamlText = YamlWriter.write(composed);
      final reparsed = toPlainMap(loadYaml(yamlText) as Map);
      expect(reparsed['log-level'], 'debug');
      expect(reparsed['rules'], composed['rules']);
      expect((reparsed['dns'] as Map)['nameserver'], ['8.8.8.8', '1.1.1.1']);
      expect((reparsed['sniffer'] as Map)['enable'], isTrue);
    });

    test('覆盖后输出与原始合并结果一致', () {
      final yaml = ConfigComposer.composeToYaml(
        baseConfig(),
        OverrideConfig.fromYaml('rules:\n  append:\n    - MATCH,DIRECT\n'),
      );
      final reparsed = toPlainMap(loadYaml(yaml) as Map);
      expect(reparsed['rules'], contains('MATCH,DIRECT'));
    });
  });

  test('规则中的注释行不会写入最终配置', () {
    final base = toPlainMap(loadYaml('rules:\n  - MATCH,DIRECT\n') as Map);
    final result = ConfigComposer.compose(
      base,
      OverrideConfig.fromYaml('rules:\n  prepend:\n    - "# 注释"\n    - "DOMAIN,a.com,DIRECT"\n'),
    );
    expect(result['rules'], ['DOMAIN,a.com,DIRECT', 'MATCH,DIRECT']);
  });
}
