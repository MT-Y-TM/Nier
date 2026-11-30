import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/proxies/proxies_providers.dart';

/// 代理页的展示偏好，持久化到 SharedPreferences，重启后保留。
class ProxyViewSettings {
  const ProxyViewSettings({
    this.sort = ProxyNodeSort.defaultOrder,
    this.grid = false,
  });

  final ProxyNodeSort sort;
  final bool grid;

  ProxyViewSettings copyWith({ProxyNodeSort? sort, bool? grid}) =>
      ProxyViewSettings(sort: sort ?? this.sort, grid: grid ?? this.grid);

  Map<String, dynamic> toJson() => {'sort': sort.name, 'grid': grid};

  factory ProxyViewSettings.fromJson(Map<String, dynamic> json) {
    final name = json['sort'] as String?;
    final sort = ProxyNodeSort.values.firstWhere(
      (value) => value.name == name,
      orElse: () => ProxyNodeSort.defaultOrder,
    );
    return ProxyViewSettings(sort: sort, grid: json['grid'] as bool? ?? false);
  }
}

class ProxyViewSettingsController extends StateNotifier<ProxyViewSettings> {
  ProxyViewSettingsController() : super(const ProxyViewSettings()) {
    _load();
  }

  static const String prefsKey = 'nier.proxy.view.v1';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic> && mounted) {
        state = ProxyViewSettings.fromJson(decoded);
      }
    } catch (_) {
      // 保持默认值
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(state.toJson()));
    } catch (_) {
      // 忽略持久化失败
    }
  }

  Future<void> setSort(ProxyNodeSort sort) async {
    state = state.copyWith(sort: sort);
    await _save();
  }

  Future<void> setGrid(bool grid) async {
    state = state.copyWith(grid: grid);
    await _save();
  }
}

final proxyViewSettingsProvider =
    StateNotifierProvider<ProxyViewSettingsController, ProxyViewSettings>(
  (ref) => ProxyViewSettingsController(),
);
