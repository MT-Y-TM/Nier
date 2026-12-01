import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config_composer.dart';

/// 自定义分流模板：把若干应用/网址指向指定代理组或节点。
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

  /// 生成规则：应用使用 PROCESS-NAME，网址/域名使用 DOMAIN-SUFFIX。
  List<String> buildRules() {
    final rules = <String>[];
    for (final app in apps) {
      final value = app.trim();
      if (value.isEmpty) continue;
      for (final target in targets) {
        rules.add('PROCESS-NAME,$value,$target');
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

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode(state.map((template) => template.toJson()).toList()),
      );
    } catch (_) {
      // 忽略持久化失败
    }
  }

  Future<void> add(RoutingTemplate template) async {
    state = [...state, template];
    await _save();
  }

  Future<void> update(RoutingTemplate template) async {
    state = [
      for (final item in state)
        if (item.id == template.id) template else item,
    ];
    await _save();
  }

  Future<void> remove(String id) async {
    state = state.where((template) => template.id != id).toList();
    await _save();
  }
}

final routingTemplatesProvider =
    StateNotifierProvider<RoutingTemplatesController, List<RoutingTemplate>>(
  (ref) => RoutingTemplatesController(),
);

/// 从本地读取所有自定义分流模板，供配置合成时自动生效。
Future<List<RoutingTemplate>> routingTemplatesFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(RoutingTemplatesController.prefsKey);
    if (raw == null || raw.isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(RoutingTemplate.fromJson)
        .where((template) => template.id.isNotEmpty)
        .toList();
  } catch (_) {
    return const [];
  }
}

/// 将自定义分流模板合成为 [OverrideConfig]：
/// - 单目标：直接生成 `PROCESS-NAME` / `DOMAIN-SUFFIX` 前置规则；
/// - 多目标：自动生成 `url-test` 分组在这些节点间自动切换可用节点，并将规则指向该分组。
OverrideConfig composeTemplatesOverride(List<RoutingTemplate> templates) {
  final rules = <String>[];
  final groups = <Map<String, dynamic>>[];
  final usedGroupNames = <String>{};

  for (final template in templates) {
    if (template.targets.isEmpty) continue;
    if (template.apps.isEmpty && template.domains.isEmpty) continue;

    final String target;
    if (template.targets.length == 1) {
      target = template.targets.first;
    } else {
      var groupName = '分流-${template.name}';
      var suffix = 2;
      while (usedGroupNames.contains(groupName)) {
        groupName = '分流-${template.name}-$suffix';
        suffix++;
      }
      usedGroupNames.add(groupName);
      groups.add({
        'name': groupName,
        'type': 'url-test',
        'proxies': template.targets,
        'url': 'https://www.gstatic.com/generate_204',
        'interval': 300,
        'tolerance': 50,
      });
      target = groupName;
    }

    final singleTarget = RoutingTemplate(
      id: template.id,
      name: template.name,
      apps: template.apps,
      domains: template.domains,
      targets: [target],
    );
    rules.addAll(singleTarget.buildRules());
  }

  return OverrideConfig(rulesPrepend: rules, proxyGroups: groups);
}
