/// 覆写规则的严格语法校验（尽量对齐 mihomo 的 ParseRule / ParseRulePayload）。
///
/// 说明：
/// - 规则按 mihomo 的解析方式按逗号切分，逻辑规则与正则类规则的内容允许包含逗号；
/// - 校验类型、内容、目标、选项以及各类 payload 的语法（CIDR、端口范围、正则等）；
/// - 最终仍以内核校验为准，这里尽量在保存前把明显的语法错误拦住。
library;

import 'dart:io';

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
  /// mihomo 支持的全部规则类型。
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
    'SRC-IP-CIDR',
    'IP-SUFFIX',
    'SRC-IP-SUFFIX',
    'SRC-PORT',
    'DST-PORT',
    'IN-PORT',
    'DSCP',
    'PROCESS-NAME',
    'PROCESS-PATH',
    'PROCESS-NAME-REGEX',
    'PROCESS-PATH-REGEX',
    'PROCESS-NAME-WILDCARD',
    'PROCESS-PATH-WILDCARD',
    'NETWORK',
    'UID',
    'IN-TYPE',
    'IN-USER',
    'IN-NAME',
    'REMATCH-NAME',
    'RULE-SET',
    'SUB-RULE',
    'AND',
    'OR',
    'NOT',
    'MATCH',
  };

  /// 规则类型对应的匹配内容说明（用于快速录入提示）。
  static const Map<String, String> payloadHints = {
    'DOMAIN': 'example.com',
    'DOMAIN-SUFFIX': 'example.com',
    'DOMAIN-KEYWORD': 'google',
    'DOMAIN-REGEX': r'^ad\..*\.com$',
    'DOMAIN-WILDCARD': '*.example.com',
    'GEOSITE': 'cn',
    'GEOIP': 'CN 或 LAN',
    'SRC-GEOIP': 'CN',
    'IP-ASN': 'AS4134 或 4134',
    'SRC-IP-ASN': 'AS4134',
    'IP-CIDR': '10.0.0.0/8',
    'IP-CIDR6': '2001:db8::/32',
    'SRC-IP-CIDR': '192.168.0.0/16',
    'IP-SUFFIX': '10.0.0.0/8',
    'SRC-IP-SUFFIX': '192.168.0.0/16',
    'SRC-PORT': '80 或 8000-9000',
    'DST-PORT': '443 或 8000-9000',
    'IN-PORT': '7890',
    'DSCP': '0-63',
    'PROCESS-NAME': 'com.android.chrome',
    'PROCESS-PATH': '/system/bin/ping',
    'PROCESS-NAME-REGEX': '.*chrome.*',
    'PROCESS-PATH-REGEX': r'/data/.*',
    'PROCESS-NAME-WILDCARD': '*chrome*',
    'PROCESS-PATH-WILDCARD': '/data/*',
    'NETWORK': 'tcp 或 udp',
    'UID': '1000 或 1000-2000',
    'IN-TYPE': 'HTTP/SOCKS5',
    'IN-USER': '用户名',
    'IN-NAME': '入站名称',
    'REMATCH-NAME': '规则名',
    'RULE-SET': '规则集名称',
    'SUB-RULE': '子规则',
    'AND': '((DOMAIN,a.com,DIRECT),(NETWORK,UDP))',
    'OR': '((DOMAIN,a.com,DIRECT),(NETWORK,UDP))',
    'NOT': '((DOMAIN,a.com,DIRECT))',
    'MATCH': '',
  };

  /// 允许额外选项的类型（mihomo ParseParams 支持的类型）。
  static const Set<String> _paramTypes = {
    'GEOIP',
    'IP-ASN',
    'IP-CIDR',
    'IP-CIDR6',
    'IP-SUFFIX',
    'RULE-SET',
  };

  static const Set<String> _logicTypes = {'AND', 'OR', 'NOT', 'SUB-RULE'};

  /// 内容中允许包含逗号、且目标在最后一段的类型。
  static const Set<String> _commaPayloadTypes = {
    ..._logicTypes,
    'DOMAIN-REGEX',
    'PROCESS-NAME-REGEX',
    'PROCESS-PATH-REGEX',
  };

  /// 校验一组规则（每项应是一行完整规则）。
  static List<RuleIssue> validate(String section, List<String> rules, {Set<String>? knownTargets}) {
    final issues = <RuleIssue>[];
    for (var index = 0; index < rules.length; index++) {
      final message = errorFor(rules[index], knownTargets: knownTargets);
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

  /// 单行校验，合法时返回 null，否则返回错误原因。
  static String? errorFor(String raw, {Set<String>? knownTargets}) {
    final rule = raw.trim();
    if (rule.isEmpty) return '规则不能为空';
    if (rule.contains('\n') || rule.contains('\r')) return '规则不能包含换行';
    // 允许 YAML 风格注释：以 # 开头的行直接忽略。
    if (rule.startsWith('#')) return null;

    final parts = rule.split(',').map((part) => part.trim()).toList();
    if (parts.isEmpty || parts[0].isEmpty) return '缺少规则类型';
    final type = parts[0].toUpperCase();

    if (!ruleTypes.contains(type)) return '未知规则类型「${parts[0]}」';

    if (type == 'MATCH') {
      if (parts.length != 2) return 'MATCH 只能写成「MATCH,策略组」';
      if (parts[1].isEmpty) return 'MATCH 目标不能为空';
      return _targetError(parts[1], knownTargets);
    }

    if (_commaPayloadTypes.contains(type)) {
      if (parts.length < 2) return '$type 缺少匹配内容';
      final target = parts.last;
      final payload = parts.sublist(1, parts.length - 1).join(',');
      if (target.isEmpty) return '$type 缺少目标（策略组/节点/DIRECT/REJECT）';
      if (payload.isEmpty) return '$type 匹配内容不能为空';
      if (type != 'SUB-RULE') {
        final targetError = _targetError(target, knownTargets);
        if (targetError != null) return targetError;
      }
      if (_logicTypes.contains(type)) {
        if (type == 'SUB-RULE') return _validateSubRulePayload(payload);
        return _validateLogic(type, payload);
      }
      return _validatePayload(type, payload);
    }

    if (parts.length < 2) return '$type 缺少匹配内容';
    final payload = parts[1];
    if (payload.isEmpty) return '$type 匹配内容不能为空';
    if (parts.length < 3) return '$type 缺少目标（策略组/节点/DIRECT/REJECT）';
    final target = parts[2];
    if (target.isEmpty) return '$type 目标不能为空';
    final targetError = _targetError(target, knownTargets);
    if (targetError != null) return targetError;

    final params = parts.length > 3 ? parts.sublist(3) : const <String>[];
    final paramError = _validateParams(type, params);
    if (paramError != null) return paramError;

    return _validatePayload(type, payload);
  }

  static String? _targetError(String target, Set<String>? knownTargets) {
    if (knownTargets == null) return null;
    if (knownTargets.isEmpty) return null;
    if (knownTargets.contains(target)) return null;
    return '动作「$target」不在当前配置的策略组/节点中';
  }
  static String? _validateParams(String type, List<String> params) {
    if (params.isEmpty) return null;
    if (!_paramTypes.contains(type)) {
      return '$type 不支持额外选项（只有 no-resolve / src 用于 GEOIP、IP-ASN、IP-CIDR、IP-SUFFIX、RULE-SET）';
    }
    for (final param in params) {
      final option = param.toLowerCase();
      if (option.isEmpty) return '规则选项不能为空';
      if (option != 'no-resolve' && option != 'src') {
        return '未知规则选项「$param」（只支持 no-resolve / src）';
      }
    }
    return null;
  }

  static String? _validatePayload(String type, String payload) {
    switch (type) {
      case 'DOMAIN':
        return _domainError(payload, suffix: false);
      case 'DOMAIN-SUFFIX':
        return _domainError(payload, suffix: true);
      case 'DOMAIN-KEYWORD':
        if (payload.contains(RegExp(r'\s'))) return '关键字不能包含空格';
        return null;
      case 'DOMAIN-REGEX':
      case 'PROCESS-NAME-REGEX':
      case 'PROCESS-PATH-REGEX':
        return _regexError(payload);
      case 'DOMAIN-WILDCARD':
      case 'PROCESS-NAME-WILDCARD':
      case 'PROCESS-PATH-WILDCARD':
        if (!RegExp(r'^[A-Za-z0-9.*?\-_/]+$').hasMatch(payload)) {
          return '通配符只能包含字母、数字、. * ? - _ /';
        }
        return null;
      case 'GEOSITE':
      case 'GEOIP':
      case 'SRC-GEOIP':
        if (!RegExp(r'^[A-Za-z0-9_!@+.\-]+$').hasMatch(payload)) {
          return '国家/地区代码格式不正确';
        }
        return null;
      case 'IP-ASN':
      case 'SRC-IP-ASN':
        if (!RegExp(r'^(AS)?\d+$', caseSensitive: false).hasMatch(payload)) {
          return 'ASN 格式不正确，例如 AS4134 或 4134';
        }
        return null;
      case 'IP-CIDR':
        return _cidrError(payload, family: 4);
      case 'IP-CIDR6':
        return _cidrError(payload, family: 6);
      case 'SRC-IP-CIDR':
      case 'IP-SUFFIX':
      case 'SRC-IP-SUFFIX':
        return _cidrError(payload, family: 0);
      case 'SRC-PORT':
      case 'DST-PORT':
      case 'IN-PORT':
        return _rangeError(payload, max: 65535, label: '端口');
      case 'DSCP':
        return _rangeError(payload, max: 63, label: 'DSCP');
      case 'UID':
        return _rangeError(payload, max: 4294967295, label: 'UID');
      case 'NETWORK':
        final network = payload.toLowerCase();
        if (network != 'tcp' && network != 'udp') return 'NETWORK 只支持 tcp 或 udp';
        return null;
      case 'IN-TYPE':
        final segments = payload.split('/');
        if (segments.any((segment) => segment.trim().isEmpty)) {
          return 'IN-TYPE 不能包含空的类型';
        }
        return null;
      case 'PROCESS-NAME':
      case 'PROCESS-PATH':
      case 'IN-USER':
      case 'IN-NAME':
      case 'REMATCH-NAME':
      case 'RULE-SET':
        if (payload.trim().isEmpty) return '$type 内容不能为空';
        return null;
      default:
        return null;
    }
  }

  static String? _domainError(String payload, {required bool suffix}) {
    if (payload.isEmpty) return '域名不能为空';
    if (payload.contains(RegExp(r'\s'))) return '域名不能包含空格';
    if (payload.contains('/')) return '域名不能包含斜杠';
    if (payload.contains(':')) return '域名不能包含端口';
    if (payload.contains('*')) {
      return suffix ? '域名后缀不支持通配符，请用 DOMAIN-WILDCARD' : 'DOMAIN 不支持通配符，请用 DOMAIN-WILDCARD';
    }
    return null;
  }

  static String? _regexError(String pattern) {
    if (pattern.trim().isEmpty) return '正则表达式不能为空';
    // Go/regexp2 支持 (?i) 等内联选项，Dart 不支持，校验前先去掉。
    final normalized = pattern.replaceFirst(RegExp(r'^\(\?[a-zA-Z]+\)'), '');
    try {
      RegExp(normalized);
      return null;
    } catch (_) {
      return '正则表达式语法错误';
    }
  }

  static String? _cidrError(String payload, {required int family}) {
    final parts = payload.split('/');
    if (parts.length != 2) return 'IP 段格式应为「地址/前缀长度」';
    final address = InternetAddress.tryParse(parts[0].trim());
    if (address == null) return 'IP 地址无效';
    final bits = int.tryParse(parts[1].trim());
    if (bits == null) return '前缀长度必须是整数';
    if (family == 4 && address.type != InternetAddressType.IPv4) {
      return 'IP-CIDR 只接受 IPv4 地址';
    }
    if (family == 6 && address.type != InternetAddressType.IPv6) {
      return 'IP-CIDR6 只接受 IPv6 地址';
    }
    final maxBits = address.type == InternetAddressType.IPv4 ? 32 : 128;
    if (bits < 0 || bits > maxBits) return '前缀长度必须在 0-$maxBits 之间';
    return null;
  }

  static String? _rangeError(String payload, {required int max, required String label}) {
    final match = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(payload);
    if (match == null) return '$label 格式应为「数字」或「起始-结束」';
    final start = int.tryParse(match.group(1)!);
    final end = match.group(2) == null ? start : int.tryParse(match.group(2)!);
    if (start == null || end == null) return '$label 数值无效';
    if (start > end) return '$label 起始值不能大于结束值';
    if (start < 0 || end > max) return '$label 必须在 0-$max 之间';
    return null;
  }

  /// SUB-RULE 的内容是被括号包裹的一条规则表达式，例如 (OR,((NETWORK,TCP),(NETWORK,UDP)))。
  static String? _validateSubRulePayload(String payload) {
    if (!payload.startsWith('(') || !payload.endsWith(')')) {
      return 'SUB-RULE 内容应写成 (规则表达式)，例如 (OR,((NETWORK,TCP),(NETWORK,UDP)))';
    }
    final inner = payload.substring(1, payload.length - 1).trim();
    if (inner.isEmpty) return 'SUB-RULE 内容不能为空';
    return _validateSubRule(inner);
  }
  static String? _validateLogic(String type, String payload) {
    if (payload.startsWith('(') != payload.endsWith(')')) {
      return '括号不匹配';
    }
    if (!payload.startsWith('(') || !payload.endsWith(')')) {
      return '$type 的匹配内容必须用括号包裹，例如 ((DOMAIN,a.com),(NETWORK,UDP))';
    }

    final subRules = <String>[];
    var depth = 0;
    var start = -1;
    for (var index = 0; index < payload.length; index++) {
      final char = payload[index];
      if (char == '(') {
        depth++;
        if (depth == 2) start = index + 1;
      } else if (char == ')') {
        depth--;
        if (depth < 0) return '括号不匹配';
        if (depth == 1 && start >= 0) {
          subRules.add(payload.substring(start, index));
          start = -1;
        }
      }
    }
    if (depth != 0) return '括号不匹配';
    if (subRules.isEmpty) return '$type 至少需要包含一条子规则';

    if ((type == 'NOT' || type == 'SUB-RULE') && subRules.length != 1) {
      return '$type 只能包含一条子规则';
    }

    for (var index = 0; index < subRules.length; index++) {
      final error = _validateSubRule(subRules[index]);
      if (error != null) return '$type 第 ${index + 1} 条子规则：$error';
    }
    return null;
  }

  /// 逻辑规则内部的子规则没有 target。
  static String? _validateSubRule(String raw) {
    final parts = raw.split(',').map((part) => part.trim()).toList();
    if (parts.isEmpty || parts[0].isEmpty) return '缺少规则类型';
    final type = parts[0].toUpperCase();
    if (!ruleTypes.contains(type)) return '未知规则类型「${parts[0]}」';
    if (type == 'MATCH' || type == 'SUB-RULE') {
      return '$type 不能作为逻辑规则的子规则';
    }

    if (_commaPayloadTypes.contains(type)) {
      final payload = parts.sublist(1).join(',');
      if (payload.isEmpty) return '$type 匹配内容不能为空';
      if (_logicTypes.contains(type)) return _validateLogic(type, payload);
      return _validatePayload(type, payload);
    }

    if (parts.length < 2) return '$type 缺少匹配内容';
    final payload = parts[1];
    if (payload.isEmpty) return '$type 匹配内容不能为空';
    final params = parts.length > 2 ? parts.sublist(2) : const <String>[];
    final paramError = _validateParams(type, params);
    if (paramError != null) return paramError;
    return _validatePayload(type, payload);
  }
}
