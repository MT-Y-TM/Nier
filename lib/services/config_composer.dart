import 'package:yaml/yaml.dart';

import 'routing_templates.dart';

/// 用户配置覆写。
///
/// 设计目标：
///  - 原始订阅配置（config.yaml）只读，永不修改；
///  - 覆写独立保存在 override.yaml；
///  - 启动/保存时把两者合并为 runtime.yaml 交给内核；
///  - 合并语义按字段类型区分，而不是简单覆盖 Map。
///
/// 支持的覆写字段（顶层键）：
/// ```yaml
/// dns:                # 与原始 dns 做深合并（Map 递归合并，列表整体替换）
///   nameserver: [...]
/// tun:                # 与原始 tun 做深合并
///   mtu: 9000
/// general:            # 与原始配置根节点同名键做深合并（不允许 rules/dns/tun/proxy-groups 等专用键）
///   mode: rule
///   log-level: debug
/// rules:
///   prepend: [...]    # 追加到规则最前面
///   append: [...]     # 追加到规则最后面
///   remove: [...]     # 删除与内容完全相同的规则
/// proxy-groups:       # 按 name 合并：同名深合并，新组追加
///   - name: 节点选择
///     proxies: [A, B]
/// proxy-groups-remove: [旧组名]
/// custom:             # 其它任意 mihomo 顶层字段，深合并；禁止 proxies / proxy-providers
///   sniffer:
///     enable: true
/// ```
class OverrideConfig {
  final Map<String, dynamic> dns;
  final Map<String, dynamic> tun;
  final Map<String, dynamic> general;
  final List<String> rulesPrepend;
  final List<String> rulesAppend;
  final List<String> rulesRemove;
  final List<Map<String, dynamic>> proxyGroups;
  final List<String> proxyGroupsRemove;
  final Map<String, dynamic> custom;
  final List<RoutingTemplate> routingTemplates;

  const OverrideConfig({
    this.dns = const {},
    this.tun = const {},
    this.general = const {},
    this.rulesPrepend = const [],
    this.rulesAppend = const [],
    this.rulesRemove = const [],
    this.proxyGroups = const [],
    this.proxyGroupsRemove = const [],
    this.custom = const {},
    this.routingTemplates = const [],
  });

  static const empty = OverrideConfig();

  /// 不允许通过覆写直接替换的键：这些字段有专门的合并语义或属于订阅核心内容。
  static const _reservedKeys = {
    'proxies',
    'proxy-providers',
    'rules',
    'proxy-groups',
    'dns',
    'tun',
  };

  bool get isEmpty =>
      dns.isEmpty &&
      tun.isEmpty &&
      general.isEmpty &&
      rulesPrepend.isEmpty &&
      rulesAppend.isEmpty &&
      rulesRemove.isEmpty &&
      proxyGroups.isEmpty &&
      proxyGroupsRemove.isEmpty &&
      custom.isEmpty &&
      routingTemplates.isEmpty;

  /// 从 YAML 文本解析覆写配置。格式错误时抛出 [FormatException]。
  factory OverrideConfig.fromYaml(String? yaml) {
    if (yaml == null || yaml.trim().isEmpty) return OverrideConfig.empty;
    final dynamic loaded;
    try {
      loaded = loadYaml(yaml);
    } catch (e) {
      throw FormatException('覆写配置 YAML 解析失败: $e');
    }
    if (loaded == null) return OverrideConfig.empty;
    if (loaded is! Map) {
      throw const FormatException('覆写配置必须是 YAML Map（键值对）');
    }
    final map = toPlainMap(loaded);
    final unknown = map.keys.where((k) => !_knownKeys.contains(k)).toList();
    if (unknown.isNotEmpty) {
      throw FormatException('无法识别的覆写字段: ${unknown.join(', ')}');
    }

    final dns = _optionalMap(map['dns'], 'dns');
    final tun = _optionalMap(map['tun'], 'tun');
    final general = _optionalMap(map['general'], 'general');
    final custom = _optionalMap(map['custom'], 'custom');

    for (final key in _reservedKeys) {
      if (general.containsKey(key)) {
        throw FormatException('general 中不能覆写 $key，请使用对应的专用覆写段');
      }
      if (custom.containsKey(key)) {
        throw FormatException('custom 中不能覆写 $key，请使用对应的专用覆写段');
      }
    }

    final rulesRaw = map['rules'];
    var prepend = <String>[];
    var append = <String>[];
    var remove = <String>[];
    if (rulesRaw != null) {
      if (rulesRaw is List) {
        // 兼容简写：rules: [ ... ] 等价于 rules.append
        append = _stringList(rulesRaw, 'rules');
      } else if (rulesRaw is Map) {
        final rulesMap = toPlainMap(rulesRaw);
        prepend = _stringList(rulesMap['prepend'], 'rules.prepend');
        append = _stringList(rulesMap['append'], 'rules.append');
        remove = _stringList(rulesMap['remove'], 'rules.remove');
        final unknownRuleKeys = rulesMap.keys
            .where((k) => k != 'prepend' && k != 'append' && k != 'remove')
            .toList();
        if (unknownRuleKeys.isNotEmpty) {
          throw FormatException('无法识别的 rules 字段: ${unknownRuleKeys.join(', ')}');
        }
      } else {
        throw const FormatException('rules 必须是列表或包含 prepend/append/remove 的 Map');
      }
    }

    final groupsRaw = map['proxy-groups'];
    final groups = <Map<String, dynamic>>[];
    if (groupsRaw != null) {
      if (groupsRaw is! List) {
        throw const FormatException('proxy-groups 必须是列表');
      }
      for (var i = 0; i < groupsRaw.length; i++) {
        final entry = groupsRaw[i];
        if (entry is! Map) {
          throw FormatException('proxy-groups[$i] 必须是 Map');
        }
        final group = toPlainMap(entry);
        if ((group['name'] as String?)?.trim().isEmpty != false) {
          throw FormatException('proxy-groups[$i] 缺少 name');
        }
        groups.add(group);
      }
    }

    final templatesRaw = map['routing-templates'];
    final templates = <RoutingTemplate>[];
    if (templatesRaw is List) {
      for (final entry in templatesRaw) {
        if (entry is Map) {
          final parsed = RoutingTemplate.fromJson(toPlainMap(entry));
          if (parsed.id.isNotEmpty || parsed.name.isNotEmpty) {
            templates.add(parsed);
          }
        }
      }
    }

    return OverrideConfig(
      dns: dns,
      tun: tun,
      general: general,
      rulesPrepend: prepend,
      rulesAppend: append,
      rulesRemove: remove,
      proxyGroups: groups,
      proxyGroupsRemove: _stringList(map['proxy-groups-remove'], 'proxy-groups-remove'),
      custom: custom,
      routingTemplates: templates,
    );
  }

  static const _knownKeys = {
    'dns',
    'tun',
    'general',
    'rules',
    'proxy-groups',
    'proxy-groups-remove',
    'custom',
    'routing-templates',
  };

  /// 生成规范化的覆写 YAML（只写入非空段）。
  Map<String, dynamic> toMap() {
    final map = <String, dynamic>{};
    if (dns.isNotEmpty) map['dns'] = dns;
    if (tun.isNotEmpty) map['tun'] = tun;
    if (general.isNotEmpty) map['general'] = general;
    if (rulesPrepend.isNotEmpty || rulesAppend.isNotEmpty || rulesRemove.isNotEmpty) {
      map['rules'] = {
        if (rulesPrepend.isNotEmpty) 'prepend': rulesPrepend,
        if (rulesAppend.isNotEmpty) 'append': rulesAppend,
        if (rulesRemove.isNotEmpty) 'remove': rulesRemove,
      };
    }
    if (proxyGroups.isNotEmpty) map['proxy-groups'] = proxyGroups;
    if (proxyGroupsRemove.isNotEmpty) map['proxy-groups-remove'] = proxyGroupsRemove;
    if (custom.isNotEmpty) map['custom'] = custom;
    if (routingTemplates.isNotEmpty) {
      map['routing-templates'] = routingTemplates.map((t) => t.toJson()).toList();
    }
    return map;
  }

  /// 覆写 YAML 文本（用于持久化）。
  String toYaml() => YamlWriter.write(toMap());

  OverrideConfig copyWith({
    Map<String, dynamic>? dns,
    Map<String, dynamic>? tun,
    Map<String, dynamic>? general,
    List<String>? rulesPrepend,
    List<String>? rulesAppend,
    List<String>? rulesRemove,
    List<Map<String, dynamic>>? proxyGroups,
    List<String>? proxyGroupsRemove,
    Map<String, dynamic>? custom,
    List<RoutingTemplate>? routingTemplates,
  }) {
    return OverrideConfig(
      dns: dns ?? this.dns,
      tun: tun ?? this.tun,
      general: general ?? this.general,
      rulesPrepend: rulesPrepend ?? this.rulesPrepend,
      rulesAppend: rulesAppend ?? this.rulesAppend,
      rulesRemove: rulesRemove ?? this.rulesRemove,
      proxyGroups: proxyGroups ?? this.proxyGroups,
      proxyGroupsRemove: proxyGroupsRemove ?? this.proxyGroupsRemove,
      custom: custom ?? this.custom,
      routingTemplates: routingTemplates ?? this.routingTemplates,
    );
  }

  static Map<String, dynamic> _optionalMap(dynamic value, String field) {
    if (value == null) return const {};
    if (value is! Map) {
      throw FormatException('$field 必须是 Map');
    }
    return toPlainMap(value);
  }

  static List<String> _stringList(dynamic value, String field) {
    if (value == null) return const [];
    if (value is! List) {
      throw FormatException('$field 必须是字符串列表');
    }
    return value.map((e) {
      if (e is String) return e;
      if (e is Map || e is List) {
        throw FormatException('$field 中只能包含字符串');
      }
      return e.toString();
    }).toList();
  }
}

/// 把 package:yaml 的 YamlMap/YamlList 递归转换为普通 Map/List。
Map<String, dynamic> toPlainMap(Map<dynamic, dynamic> source) {
  final result = <String, dynamic>{};
  source.forEach((key, value) {
    result[key.toString()] = _toPlainValue(value);
  });
  return result;
}

dynamic _toPlainValue(dynamic value) {
  if (value is YamlMap || value is Map) {
    return toPlainMap(value as Map);
  }
  if (value is YamlList || value is List) {
    return (value as List).map(_toPlainValue).toList();
  }
  return value;
}

/// 合并原始配置与覆写，返回最终运行配置。
class ConfigComposer {
  const ConfigComposer._();

  static Map<String, dynamic> compose(
    Map<String, dynamic> base,
    OverrideConfig override,
  ) {
    final result = _deepCopy(base);

    // 1. custom：任意顶层字段深合并
    if (override.custom.isNotEmpty) {
      _deepMerge(result, override.custom);
    }

    // 2. general：顶层同名键深合并
    if (override.general.isNotEmpty) {
      _deepMerge(result, override.general);
    }

    // 3. dns / tun：段内深合并（列表整体替换）
    if (override.dns.isNotEmpty) {
      final dns = _asMap(result['dns']);
      _deepMerge(dns, override.dns);
      result['dns'] = dns;
    }
    if (override.tun.isNotEmpty) {
      final tun = _asMap(result['tun']);
      _deepMerge(tun, override.tun);
      result['tun'] = tun;
    }

    // 4. proxy-groups：按 name 合并，支持删除
    if (override.proxyGroups.isNotEmpty || override.proxyGroupsRemove.isNotEmpty) {
      final groups = _asGroupList(result['proxy-groups']);
      if (override.proxyGroupsRemove.isNotEmpty) {
        groups.removeWhere(
          (group) => override.proxyGroupsRemove.contains(group['name']),
        );
      }
      for (final overrideGroup in override.proxyGroups) {
        final name = overrideGroup['name'];
        final index = groups.indexWhere((g) => g['name'] == name);
        if (index >= 0) {
          _deepMerge(groups[index], overrideGroup);
        } else {
          groups.add(_deepCopy(overrideGroup));
        }
      }
      result['proxy-groups'] = groups;
    }

    // 5. routing-templates：优先级最高，生成的规则应位于所有前置/追加规则之前
    var templateRules = <String>[];
    if (override.routingTemplates.isNotEmpty) {
      final available = <String>{};
      final rawProxies = result['proxies'];
      if (rawProxies is List) {
        for (final item in rawProxies) {
          if (item is Map && item['name'] is String) {
            available.add(item['name'] as String);
          }
        }
      }
      final existingGroups = _asGroupList(result['proxy-groups']);
      for (final group in existingGroups) {
        final name = group['name'];
        if (name is String && name.isNotEmpty) available.add(name);
      }

      final composed = composeTemplatesSafe(
        override.routingTemplates,
        availableTargets: available.isEmpty ? null : available,
      );
      templateRules = composed.rulesPrepend;
      if (composed.proxyGroups.isNotEmpty) {
        for (final generated in composed.proxyGroups) {
          final name = generated['name'];
          final index = existingGroups.indexWhere((g) => g['name'] == name);
          if (index >= 0) {
            existingGroups[index] = _deepCopy(generated);
          } else {
            existingGroups.add(_deepCopy(generated));
          }
        }
        result['proxy-groups'] = existingGroups;
      }
    }

    // 6. rules：模板 > 前置/追加/删除 > 订阅原始规则
    final hasRuleChanges = templateRules.isNotEmpty ||
        override.rulesPrepend.isNotEmpty ||
        override.rulesAppend.isNotEmpty ||
        override.rulesRemove.isNotEmpty;
    if (hasRuleChanges) {
      final baseRules = _asStringList(result['rules']);
      final remove = override.rulesRemove
          .where((rule) => !_isRuleComment(rule))
          .toList();
      final kept = baseRules.where((rule) => !remove.contains(rule)).toList();
      result['rules'] = [
        ...templateRules.where((rule) => !_isRuleComment(rule)),
        ...override.rulesPrepend.where((rule) => !_isRuleComment(rule)),
        ...override.rulesAppend.where((rule) => !_isRuleComment(rule)),
        ...kept,
      ];
    }

    return result;
  }

  /// 合并并输出最终 YAML。
  static String composeToYaml(
    Map<String, dynamic> base,
    OverrideConfig override,
  ) {
    return YamlWriter.write(compose(base, override));
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> source) {
    final result = <String, dynamic>{};
    source.forEach((key, value) {
      result[key] = _copyValue(value);
    });
    return result;
  }

  static dynamic _copyValue(dynamic value) {
    if (value is Map) {
      return _deepCopy(toPlainMap(value));
    }
    if (value is List) {
      return value.map(_copyValue).toList();
    }
    return value;
  }

  static void _deepMerge(Map<String, dynamic> target, Map<String, dynamic> patch) {
    patch.forEach((key, value) {
      if (value is Map && value.isNotEmpty && target[key] is Map) {
        _deepMerge(_asMap(target[key]), toPlainMap(value));
      } else {
        target[key] = _copyValue(value);
      }
    });
  }

  static Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map) return toPlainMap(value);
    return <String, dynamic>{};
  }

  static List<Map<String, dynamic>> _asGroupList(dynamic value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((e) => toPlainMap(e))
        .toList();
  }

  static bool _isRuleComment(String line) {
    final trimmed = line.trim();
    return trimmed.isEmpty || trimmed.startsWith('#');
  }

  static List<String> _asStringList(dynamic value) {
    if (value is! List) return <String>[];
    return value.map((e) => e.toString()).toList();
  }
}

/// 轻量 YAML 输出器：只支持 Map / List / 标量，输出块风格 YAML。
/// 对于字符串按需加双引号，避免 `:`、`#`、布尔/数字样字符串被误解析。
class YamlWriter {
  const YamlWriter._();

  static String write(Object? value) {
    final buffer = StringBuffer();
    _writeValue(buffer, value, 0, inList: false);
    return buffer.toString();
  }

  static void _writeValue(StringBuffer buffer, Object? value, int indent, {required bool inList}) {
    final pad = ' ' * indent;
    if (value is Map) {
      if (value.isEmpty) {
        buffer.writeln('$pad{}');
        return;
      }
      value.forEach((key, item) {
        final keyText = _scalar(key);
        if (_isBlock(item)) {
          buffer.writeln('$pad$keyText:');
          _writeValue(buffer, item, indent + 2, inList: false);
        } else {
          buffer.writeln('$pad$keyText: ${_scalar(item)}');
        }
      });
      return;
    }
    if (value is List) {
      if (value.isEmpty) {
        buffer.writeln('$pad[]');
        return;
      }
      for (final item in value) {
        if (_isBlock(item)) {
          buffer.writeln('$pad-');
          _writeValue(buffer, item, indent + 2, inList: true);
        } else {
          buffer.writeln('$pad- ${_scalar(item)}');
        }
      }
      return;
    }
    buffer.writeln('$pad${_scalar(value)}');
  }

  static bool _isBlock(Object? value) => value is Map || value is List;

  static String _scalar(Object? value) {
    if (value == null) return 'null';
    if (value is bool || value is num) return value.toString();
    final text = value.toString();
    if (text.isEmpty) return '""';
    if (_needsQuote(text)) {
      final escaped = text
          .replaceAll(r'\', r'\\')
          .replaceAll('"', r'\"')
          .replaceAll('\n', r'\n')
          .replaceAll('\r', r'\r')
          .replaceAll('\t', r'\t');
      return '"$escaped"';
    }
    return text;
  }

  static bool _needsQuote(String text) {
    if (text.trim() != text) return true;
    if (text.isEmpty) return true;
    final lower = text.toLowerCase();
    if (lower == 'null' || lower == 'true' || lower == 'false' || lower == '~') return true;
    if (num.tryParse(text) != null) return true;
    if (text.contains(RegExp(r'[:#\[\]{}&*!|>''"%@`]'))) return true;
    if (text.contains('\n') || text.contains('\r') || text.contains('\t')) return true;
    if (text.startsWith('-') || text.startsWith('?')) return true;
    return false;
  }
}
