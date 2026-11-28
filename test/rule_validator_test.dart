import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/rule_validator.dart';

void main() {
  group('RuleValidator', () {
    test('接受常见合法规则', () {
      final issues = RuleValidator.validate('前置规则', [
        'DOMAIN-SUFFIX,example.com,REJECT',
        'DOMAIN-KEYWORD,google,节点选择',
        'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
        'MATCH,飞鸟云',
        'AND,((DOMAIN,example.com,DIRECT),(NETWORK,UDP)),REJECT',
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
      expect(issues[1].message, contains('至少需要'));
      expect(issues[2].message, contains('缺少目标'));
      expect(issues[3].message, contains('MATCH'));
      expect(issues[4].message, contains('不能为空'));
    });

    test('拒绝错误选项与 IP 前缀', () {
      final issues = RuleValidator.validate('追加规则', [
        'DOMAIN-SUFFIX,example.com,DIRECT,unknown-option',
        'IP-CIDR,10.0.0.0,DIRECT',
        'AND,((DOMAIN,example.com,DIRECT),REJECT',
      ]);
      expect(issues, hasLength(3));
      expect(issues[0].message, contains('未知规则选项'));
      expect(issues[1].message, contains('前缀长度'));
      expect(issues[2].message, contains('括号不匹配'));
    });
  });
}
