import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/rule_validator.dart';

void main() {
  group('RuleValidator 基础', () {
    test('接受常见合法规则', () {
      final issues = RuleValidator.validate('前置规则', [
        'DOMAIN-SUFFIX,example.com,REJECT',
        'DOMAIN-KEYWORD,google,节点选择',
        'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
        'MATCH,飞鸟云',
        'AND,((DOMAIN,example.com),(NETWORK,UDP)),REJECT',
      ]);
      expect(issues, isEmpty);
    });

    test('拒绝未知类型与缺字段', () {
      final issues = RuleValidator.validate('前置规则', [
        'NOT-A-TYPE,example.com,DIRECT',
        'DOMAIN-SUFFIX',
        'DOMAIN-SUFFIX,example.com',
        'MATCH',
        '',
      ]);
      expect(issues, hasLength(5));
      expect(issues[0].message, contains('未知规则类型'));
      expect(issues[1].message, contains('缺少匹配内容'));
      expect(issues[2].message, contains('缺少目标'));
      expect(issues[3].message, contains('MATCH'));
      expect(issues[4].message, contains('不能为空'));
    });
  });

  group('RuleValidator 严格语法', () {
    test('接受端口、CIDR、逻辑与规则集语法', () {
      final issues = RuleValidator.validate('前置规则', [
        'GEOIP,CN,DIRECT,no-resolve',
        'IP-CIDR6,2001:db8::/32,DIRECT,no-resolve',
        'DST-PORT,8000-9000,REJECT',
        'SRC-PORT,80,DIRECT',
        'NETWORK,UDP,REJECT',
        'DOMAIN-WILDCARD,*.example.com,DIRECT',
        r'DOMAIN-REGEX,^ad\..*\.com$,REJECT',
        'RULE-SET,my-set,DIRECT,no-resolve',
        'SUB-RULE,(OR,((NETWORK,TCP),(NETWORK,UDP))),sub-rule-name1',
      ]);
      expect(issues, isEmpty, reason: issues.map((e) => e.description).join('\n'));
    });

    test('拒绝错误选项与 IP/端口', () {
      final issues = RuleValidator.validate('追加规则', [
        'DOMAIN-SUFFIX,example.com,DIRECT,unknown-option',
        'IP-CIDR,10.0.0.0,DIRECT',
        'IP-CIDR,2001:db8::/32,DIRECT',
        'IP-CIDR6,10.0.0.0/8,DIRECT',
        'DST-PORT,70000,REJECT',
        'NETWORK,ICMP,REJECT',
        'DOMAIN,exa mple.com,DIRECT',
        'AND,((DOMAIN,example.com),(NETWORK,UDP),REJECT',
      ]);
      expect(issues, hasLength(8));
      expect(issues[0].message, contains('不支持额外选项'));
      expect(issues[1].message, contains('前缀长度'));
      expect(issues[2].message, contains('IPv4'));
      expect(issues[3].message, contains('IPv6'));
      expect(issues[4].message, contains('端口'));
      expect(issues[5].message, contains('tcp 或 udp'));
      expect(issues[6].message, contains('空格'));
      expect(issues[7].message, contains('括号'));
    });

    test('逻辑规则子规则也必须有合法内容', () {
      final issues = RuleValidator.validate('前置规则', [
        'AND,((DOMAIN,),(NETWORK,UDP)),REJECT',
        'NOT,((MATCH,DIRECT)),REJECT',
      ]);
      expect(issues, hasLength(2));
      expect(issues[0].message, contains('子规则'));
      expect(issues[1].message, contains('不能作为逻辑规则的子规则'));
    });

    actionTargetChecks();
    commentHandlingChecks();

    test('正则表达式语法错误会被拦截', () {
      final issues = RuleValidator.validate('前置规则', [
        r'DOMAIN-REGEX,[,DIRECT',
      ]);
      expect(issues, hasLength(1));
      expect(issues[0].message, contains('正则'));
    });
  });
}

void actionTargetChecks() {
  test('可选择校验动作是否存在于当前配置', () {
    expect(
      RuleValidator.errorFor('DOMAIN,example.com,飞鸟云', knownTargets: {'DIRECT', 'REJECT'}),
      contains('不在当前配置'),
    );
    expect(
      RuleValidator.errorFor('DOMAIN,example.com,飞鸟云', knownTargets: {}),
      isNull,
    );
    expect(
      RuleValidator.errorFor('DOMAIN,example.com,DIRECT', knownTargets: {'DIRECT'}),
      isNull,
    );
    expect(
      RuleValidator.errorFor(
        'SUB-RULE,(OR,((NETWORK,TCP))),my-sub-rule',
        knownTargets: {'DIRECT'},
      ),
      isNull,
    );
  });
}

void commentHandlingChecks() {
  test('规则行支持 # 注释', () {
    expect(RuleValidator.errorFor('# 这是注释'), isNull);
    expect(RuleValidator.errorFor('   # 缩进注释'), isNull);
    expect(RuleValidator.errorFor('#'), isNull);
  });
}
