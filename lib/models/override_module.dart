import 'dart:convert';

/// 一个可挂载的配置覆写模块（参考 mihomo-party 的 Override 概念）。
///
/// - 内容是一段符合 Nier 覆写协议的 YAML（dns/tun/general/rules/proxy-groups/custom）；
/// - `enabled` 为关闭时不会参与合并；
/// - `global` 为 true 时应用到所有配置，否则只应用到挂载了它的配置。
class OverrideModule {
  final String id;
  final String name;
  final bool enabled;
  final bool global;
  final String content;
  final DateTime updatedAt;

  const OverrideModule({
    required this.id,
    required this.name,
    this.enabled = true,
    this.global = false,
    this.content = '',
    required this.updatedAt,
  });

  bool get isEmptyContent => content.trim().isEmpty;

  OverrideModule copyWith({
    String? name,
    bool? enabled,
    bool? global,
    String? content,
    DateTime? updatedAt,
  }) {
    return OverrideModule(
      id: id,
      name: name ?? this.name,
      enabled: enabled ?? this.enabled,
      global: global ?? this.global,
      content: content ?? this.content,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'enabled': enabled,
        'global': global,
        'content': content,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory OverrideModule.fromJson(Map<String, dynamic> json) {
    return OverrideModule(
      id: json['id'] as String? ?? DateTime.now().millisecondsSinceEpoch.toString(),
      name: json['name'] as String? ?? '未命名覆写',
      enabled: json['enabled'] as bool? ?? true,
      global: json['global'] as bool? ?? false,
      content: json['content'] as String? ?? '',
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
    );
  }

  static List<OverrideModule> listFromJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((item) => OverrideModule.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  static String listToJson(List<OverrideModule> modules) {
    return jsonEncode(modules.map((m) => m.toJson()).toList());
  }
}
