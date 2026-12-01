import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用分流模式。
enum AppRoutingMode {
  off('off', '关闭'),
  allow('allow', '仅代理所选应用'),
  block('block', '所选应用直连');

  const AppRoutingMode(this.wire, this.label);
  final String wire;
  final String label;

  static AppRoutingMode fromWire(String value) {
    return AppRoutingMode.values.firstWhere(
      (mode) => mode.wire == value,
      orElse: () => AppRoutingMode.off,
    );
  }
}

class AppRoutingSettings {
  const AppRoutingSettings({
    this.mode = AppRoutingMode.off,
    this.packages = const <String>{},
  });

  final AppRoutingMode mode;
  final Set<String> packages;

  bool get isActive => mode != AppRoutingMode.off && packages.isNotEmpty;

  AppRoutingSettings copyWith({
    AppRoutingMode? mode,
    Set<String>? packages,
  }) {
    return AppRoutingSettings(
      mode: mode ?? this.mode,
      packages: packages ?? this.packages,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.wire,
        'packages': packages.toList()..sort(),
      };

  factory AppRoutingSettings.fromJson(Map<String, dynamic> json) {
    return AppRoutingSettings(
      mode: AppRoutingMode.fromWire(json['mode'] as String? ?? 'off'),
      packages: ((json['packages'] as List<dynamic>?) ?? const [])
          .whereType<String>()
          .toSet(),
    );
  }
}

class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.label,
    required this.isSystem,
  });

  final String packageName;
  final String label;
  final bool isSystem;

  factory InstalledApp.fromJson(Map<String, dynamic> json) {
    return InstalledApp(
      packageName: json['package'] as String? ?? '',
      label: json['label'] as String? ?? '',
      isSystem: json['system'] as bool? ?? false,
    );
  }

  static List<InstalledApp> parseList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(InstalledApp.fromJson)
          .where((app) => app.packageName.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// 解析并按「初始已选置顶，其余按名称升序」排序，适合在独立 Isolate 中执行。
  static List<InstalledApp> parseAndSort(String raw, Set<String> pinned) {
    final list = parseList(raw).toList();
    list.sort((a, b) {
      final ap = pinned.contains(a.packageName);
      final bp = pinned.contains(b.packageName);
      if (ap != bp) return ap ? -1 : 1;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    return List.unmodifiable(list);
  }
}

/// 在独立 Isolate 中解析并排序应用列表（顶层函数避免闭包捕获 Flutter State/BuildContext）。
Future<List<InstalledApp>> parseAndSortAppsInIsolate(
  String raw,
  Set<String> pinned,
) {
  final pinnedCopy = Set<String>.from(pinned);
  return Isolate.run(() => InstalledApp.parseAndSort(raw, pinnedCopy));
}

class AppRoutingSettingsController extends StateNotifier<AppRoutingSettings> {
  AppRoutingSettingsController() : super(const AppRoutingSettings()) {
    _load();
  }

  static const String prefsKey = 'nier.appRouting.v1';

  Future<void> _load() async {
    final settings = await appRoutingSettingsFromPrefs();
    if (mounted) state = settings;
  }

  Future<void> save(AppRoutingSettings settings) async {
    state = settings;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(settings.toJson()));
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

final appRoutingSettingsProvider =
    StateNotifierProvider<AppRoutingSettingsController, AppRoutingSettings>(
  (ref) => AppRoutingSettingsController(),
);

Future<AppRoutingSettings> appRoutingSettingsFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppRoutingSettingsController.prefsKey);
    if (raw == null || raw.isEmpty) return const AppRoutingSettings();
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return AppRoutingSettings.fromJson(decoded);
    }
  } catch (_) {
    // 读取失败按关闭处理
  }
  return const AppRoutingSettings();
}
