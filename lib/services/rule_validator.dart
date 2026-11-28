/// 覆写规则的本地语法校验。
///
/// 只做「保存前能发现的明显错误」检查（类型拼写、缺少字段、选项拼写、
/// 括号不配对等），最终仍以内核校验为准。
library;

class RuleIssue {
  final String section;
  final int line;
  final String rule;
  final String message;

  const RuleIssue({
    required this.section,
    required this.line,
    required this.rule,
    required this.message,
  });

  String get description => '$section第 $line 行：$message（$rule）';
}

abstract final class RuleValidator {
  /// 常见 mihomo 规则类型。
  static const Set<String> ruleTypes = {
    'DOMAIN',
    'DOMAIN-SUFFIX',
    'DOMAIN-KEYWORD',
    'DOMAIN-REGEX',
    'DOMAIN-WILDCARD',
    'GEOSITE',
    'GEOIP',
    'SRC-GEOIP',
    'IP-ASN',
    'SRC-IP-ASN',
    'IP-CIDR',
    'IP-CIDR6',
    'IP-SUFFIX',
    'SRC-IP-CIDR',
    'DST-PORT',
    'SRC-PORT',
    'IN-PORT',
    'IN-TYPE',
    'IN-USER',
    'IN-NAME',
    'PROCESS-NAME',
    'PROCESS-PATH',
    'PROCESS-NAME-REGEX',
    'PROCESS-PATH-REGEX',
    'UID',
    'NETWORK',
    'DSCP',
    'RULE-SET',
    'MATCH',
  };

  /// 支持逻辑运算的规则类型。
  static const Set<String> logicTypes = {'AND', 'OR', 'NOT', 'SUB-RULE'};

  /// 允许出现在规则末尾的选项。
  static const Set<String> allowedOptions = {'no-resolve', 'src'};

  /// 校验一组规则（每项应是一行完整规则）。
  static List<RuleIssue> validate(String section, List<String> rules) {
    final issues = <RuleIssue>[];
    for (var index = 0; index < rules.length; index++) {
      final message = validateOne(rules[index]);
      if (message != null) {
        issues.add(
          RuleIssue(
            section: section,
            line: index + 1,
            rule: rules[index],
            message: message,
          ),
        );
      }
    }
    return issues;
  }

  /// 校验单条规则，合法时返回 null。
  static String? validateOne(String raw) {
    final rule = raw.trim();
    if (rule.isEmpty) return '规则不能为空';
    if (rule.contains('\n') || rule.contains('\r')) return '规则不能包含换行';

    final upper = rule.toUpperCase();
    for (final logic in logicTypes) {
      if (upper.startsWith('$logic,')) {
        return _validateLogic(logic, rule);
      }
    }

    final parts = rule.split(',').map((part) => part.trim()).toList();
    if (parts.length < 2) {
      if (parts[0].toUpperCase() == 'MATCH') {
        return 'MATCH 需要写成「MATCH,策略组」';
      }
      return '至少需要「类型,目标」两段';
    }

    final type = parts[0].toUpperCase();
    if (type == 'MATCH') {
      if (parts.length != 2) return 'MATCH 只能写成「MATCH,策略组」';
      if (parts[1].isEmpty) return 'MATCH 的目标不能为空';
      return null;
    }

    if (!ruleTypes.contains(type)) {
      return '未知规则类型「${parts[0]}」';
    }
    if (parts[1].isEmpty) return '规则内容不能为空';
    if (parts.length < 3) return '缺少目标（策略组 / 节点）';
    if (parts[2].isEmpty) return '目标不能为空';

    // IP-CIDR / IP-CIDR6 等需要带前缀长度
    if ((type == 'IP-CIDR' || type == 'IP-CIDR6' || type == 'SRC-IP-CIDR') &&
        !parts[1].contains('/')) {
      return '$type 的地址需要包含前缀长度，例如 10.0.0.0/8';
    }

    for (var index = 3; index < parts.length; index++) {
      final option = parts[index].toLowerCase();
      if (option.isEmpty) return '第 ${index + 1} 段不能为空';
      if (!allowedOptions.contains(option)) {
        return '未知规则选项「${parts[index]}」';
      }
    }
    return null;
  }

  static String? _validateLogic(String logic, String rule) {
    var depth = 0;
    for (final unit in rule.split('')) {
      if (unit == '(') depth++;
      if (unit == ')') {
        depth--;
        if (depth < 0) return '括号不匹配';
      }
    }
    if (depth != 0) return '括号不匹配';

    // 逻辑规则形如 AND,((...),(...)),策略组：取最后一个逗号后的目标
    final lastComma = rule.lastIndexOf(',');
    if (lastComma <= 0) return '$logic 规则缺少目标';
    final target = rule.substring(lastComma + 1).trim();
    if (target.isEmpty) return '$logic 规则的目标不能为空';
    if (target.contains('(') || target.contains(')')) return '目标不能包含括号';
    return null;
  }
}
