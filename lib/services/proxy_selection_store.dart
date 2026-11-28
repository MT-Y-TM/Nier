import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 代理组节点选择记忆。
///
/// 内核本身不保证在重载配置或重启后保留手动选择，因此这里按「配置 id + 分组名」
/// 持久化用户最近一次选择的节点，连接/重载后自动重新应用。
class ProxySelectionStore {
  static const String _prefsKey = 'nier.proxy.selections';

  static ProxySelectionStore? _instance;

  final SharedPreferences _prefs;
  Map<String, Map<String, String>>? _cache;

  ProxySelectionStore._(this._prefs);

  static Future<ProxySelectionStore> instance() async {
    if (_instance != null) return _instance!;
    final prefs = await SharedPreferences.getInstance();
    final store = ProxySelectionStore._(prefs);
    _instance = store;
    return store;
  }

  Map<String, Map<String, String>> _load() {
    if (_cache != null) return _cache!;
    final raw = _prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) {
      _cache = {};
      return _cache!;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _cache = {};
        return _cache!;
      }
      _cache = {
        for (final entry in decoded.entries)
          if (entry.value is Map)
            entry.key.toString(): {
              for (final item in (entry.value as Map).entries)
                if (item.value is String) item.key.toString(): item.value as String,
            },
      };
    } catch (_) {
      _cache = {};
    }
    return _cache!;
  }

  /// 某个配置记住的分组 → 节点映射。
  Map<String, String> forProfile(String profileId) {
    return Map.unmodifiable(_load()[profileId] ?? const <String, String>{});
  }

  Future<void> save(String profileId, String group, String node) async {
    if (profileId.isEmpty || group.isEmpty || node.isEmpty) return;
    final all = _load();
    final selections = Map<String, String>.from(all[profileId] ?? const {});
    if (selections[group] == node) return;
    selections[group] = node;
    all[profileId] = selections;
    await _prefs.setString(_prefsKey, jsonEncode(all));
  }

  Future<void> clearProfile(String profileId) async {
    final all = _load();
    if (all.remove(profileId) == null) return;
    await _prefs.setString(_prefsKey, jsonEncode(all));
  }
}
