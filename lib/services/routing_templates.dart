import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'rule_validator.dart';

/// 自定义分流模板：把若干应用/网址指向指定代理组或节点。
///
/// 模板归属于各自的覆写模块（持久化在覆写 YAML 的 `routing-templates` 段中），
/// 不会在不同覆写模块之间串用。
class RoutingTemplate {
  const RoutingTemplate({
    required this.id,
    required this.name,
    required this.apps,
    required this.domains,
    required this.targets,
  });

  final String id;
  final String name;
  final List<String> apps;
  final List<String> domains;
  final List<String> targets;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'apps': apps,
        'domains': domains,
        'targets': targets,
      };

  factory RoutingTemplate.fromJson(Map<String, dynamic> json) {
    return RoutingTemplate(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '未命名模板',
      apps: ((json['apps'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toList(),
      domains: ((json['domains'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toList(),
      targets: ((json['targets'] as List<dynamic>?) ??
              (json['target'] == null ? const [] : [json['target']]))
          .whereType<String>()
          .toList(),
    );
  }

  /// 生成规则：完整路径使用 PROCESS-PATH，应用名/包名使用 PROCESS-NAME，网址/域名使用 DOMAIN-SUFFIX。
  List<String> buildRules() {
    final rules = <String>[];
    for (final app in apps) {
      final value = app.trim();
      if (value.isEmpty) continue;
      final isPath = value.contains(r'\') || value.contains('/');
      final ruleType = isPath ? 'PROCESS-PATH' : 'PROCESS-NAME';
      for (final target in targets) {
        rules.add('$ruleType,$value,$target');
      }
    }
    for (final raw in domains) {
      var value = raw.trim();
      if (value.isEmpty) continue;
      // 允许粘贴完整 URL，只取主机名作为域名后缀。
      if (value.contains('://')) {
        value = Uri.tryParse(value)?.host ?? value;
      } else {
        value = value.split('/').first;
      }
      value = value.replaceFirst(RegExp(r'^\.'), '');
      if (value.isEmpty) continue;
      for (final target in targets) {
        rules.add('DOMAIN-SUFFIX,$value,$target');
      }
    }
    return rules;
  }
}

/// 分流模板容错合成结果：有效规则、自动切换分组与被忽略的错误提示。
class TemplateComposeResult {
  const TemplateComposeResult({
    required this.rulesPrepend,
    required this.proxyGroups,
    this.warnings = const [],
  });

  final List<String> rulesPrepend;
  final List<Map<String, dynamic>> proxyGroups;
  final List<String> warnings;

  bool get isEmpty => rulesPrepend.isEmpty && proxyGroups.isEmpty;
}

const _builtinTargets = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE'};

/// 将自定义分流模板安全合成为规则与 `url-test` 自动切换分组：
/// - 单目标：直接生成 `PROCESS-NAME` / `DOMAIN-SUFFIX` 前置规则；
/// - 多目标：自动生成 `url-test` 分组在目标节点间自动切换可用节点；
/// - 若存在无效目标或非法规则：记录警告并自动忽略，保证不阻断核心代理运行。
TemplateComposeResult composeTemplatesSafe(
  List<RoutingTemplate> templates, {
  Set<String>? availableTargets,
}) {
  final rules = <String>[];
  final groups = <Map<String, dynamic>>[];
  final warnings = <String>[];
  final usedGroupNames = <String>{};

  for (final template in templates) {
    if (template.apps.isEmpty && template.domains.isEmpty) {
      warnings.add('模板「${template.name}」未配置应用或网址，已忽略');
      continue;
    }

    final validTargets = <String>[];
    for (final rawTarget in template.targets) {
      final target = rawTarget.trim();
      if (target.isEmpty) continue;
      final isBuiltin = _builtinTargets.contains(target.toUpperCase());
      if (availableTargets != null && !isBuiltin && !availableTargets.contains(target)) {
        warnings.add('模板「${template.name}」目标「$target」不存在，已忽略');
        continue;
      }
      if (!validTargets.contains(target)) {
        validTargets.add(target);
      }
    }

    if (validTargets.isEmpty) {
      warnings.add('模板「${template.name}」没有可用目标节点，已跳过');
      continue;
    }

    final String ruleTarget;
    Map<String, dynamic>? generatedGroup;
    if (validTargets.length == 1) {
      ruleTarget = validTargets.first;
    } else {
      var groupName = '分流-${template.name}';
      var suffix = 2;
      while (usedGroupNames.contains(groupName) ||
          (availableTargets?.contains(groupName) ?? false)) {
        groupName = '分流-${template.name}-$suffix';
        suffix++;
      }
      usedGroupNames.add(groupName);
      generatedGroup = {
        'name': groupName,
        'type': 'url-test',
        'proxies': validTargets,
        'url': 'https://www.gstatic.com/generate_204',
        'interval': 300,
        'tolerance': 50,
      };
      ruleTarget = groupName;
    }

    final singleTarget = RoutingTemplate(
      id: template.id,
      name: template.name,
      apps: template.apps,
      domains: template.domains,
      targets: [ruleTarget],
    );
    final candidateRules = singleTarget.buildRules();
    final validRules = <String>[];
    for (final rule in candidateRules) {
      final error = RuleValidator.errorFor(rule);
      if (error != null) {
        warnings.add('模板「${template.name}」规则「$rule」无效（$error），已忽略');
        continue;
      }
      validRules.add(rule);
    }

    if (validRules.isEmpty) {
      warnings.add('模板「${template.name}」未生成有效规则，已跳过');
      continue;
    }

    if (generatedGroup != null) {
      groups.add(generatedGroup);
    }
    rules.addAll(validRules);
  }

  return TemplateComposeResult(
    rulesPrepend: rules,
    proxyGroups: groups,
    warnings: warnings,
  );
}

class RoutingTemplatesController extends StateNotifier<List<RoutingTemplate>> {
  RoutingTemplatesController() : super(const []) {
    _load();
  }

  static const String prefsKey = 'nier.routingTemplates.v1';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List && mounted) {
        state = decoded
            .whereType<Map<String, dynamic>>()
            .map(RoutingTemplate.fromJson)
            .where((template) => template.id.isNotEmpty)
            .toList();
      }
    } catch (_) {
      // 保持空列表
    }
  }
}

final routingTemplatesProvider =
    StateNotifierProvider<RoutingTemplatesController, List<RoutingTemplate>>(
  (ref) => RoutingTemplatesController(),
);
