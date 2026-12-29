import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

import 'config_composer.dart';

class KernelSettings {
  const KernelSettings({
    this.mixedEnabled = true,
    this.mixedPort = 7890,
    this.socksEnabled = true,
    this.socksPort = 7891,
    this.httpEnabled = true,
    this.httpPort = 7892,
    this.controllerHost = '127.0.0.1',
    this.controllerPort = 7893,
    this.ipv6 = false,
    this.tunEnabled = false,
    this.tunStack = 'mixed',
    this.tunStrictRoute = true,
    this.tunAutoRoute = true,
    this.tunAutoDetectInterface = true,
    this.tunSkipSystemProxy = true,
    this.tunMtu = 9000,
  });

  final bool mixedEnabled;
  final int mixedPort;
  final bool socksEnabled;
  final int socksPort;
  final bool httpEnabled;
  final int httpPort;
  final String controllerHost;
  final int controllerPort;
  final bool ipv6;
  // Windows TUN 虚拟网卡设置（参考 Clash Verge Rev / Clash Party 标准字段）
  final bool tunEnabled;
  final String tunStack;
  final bool tunStrictRoute;
  final bool tunAutoRoute;
  final bool tunAutoDetectInterface;
  final bool tunSkipSystemProxy;
  final int tunMtu;

  KernelSettings copyWith({
    bool? mixedEnabled,
    int? mixedPort,
    bool? socksEnabled,
    int? socksPort,
    bool? httpEnabled,
    int? httpPort,
    String? controllerHost,
    int? controllerPort,
    bool? ipv6,
    bool? tunEnabled,
    String? tunStack,
    bool? tunStrictRoute,
    bool? tunAutoRoute,
    bool? tunAutoDetectInterface,
    bool? tunSkipSystemProxy,
    int? tunMtu,
  }) {
    return KernelSettings(
      mixedEnabled: mixedEnabled ?? this.mixedEnabled,
      mixedPort: mixedPort ?? this.mixedPort,
      socksEnabled: socksEnabled ?? this.socksEnabled,
      socksPort: socksPort ?? this.socksPort,
      httpEnabled: httpEnabled ?? this.httpEnabled,
      httpPort: httpPort ?? this.httpPort,
      controllerHost: controllerHost ?? this.controllerHost,
      controllerPort: controllerPort ?? this.controllerPort,
      ipv6: ipv6 ?? this.ipv6,
      tunEnabled: tunEnabled ?? this.tunEnabled,
      tunStack: tunStack ?? this.tunStack,
      tunStrictRoute: tunStrictRoute ?? this.tunStrictRoute,
      tunAutoRoute: tunAutoRoute ?? this.tunAutoRoute,
      tunAutoDetectInterface:
          tunAutoDetectInterface ?? this.tunAutoDetectInterface,
      tunSkipSystemProxy: tunSkipSystemProxy ?? this.tunSkipSystemProxy,
      tunMtu: (tunMtu ?? this.tunMtu).clamp(1280, 9000),
    );
  }

  Map<String, dynamic> toJson() => {
    'mixedEnabled': mixedEnabled,
    'mixedPort': mixedPort,
    'socksEnabled': socksEnabled,
    'socksPort': socksPort,
    'httpEnabled': httpEnabled,
    'httpPort': httpPort,
    'controllerHost': controllerHost,
    'controllerPort': controllerPort,
    'ipv6': ipv6,
    'tunEnabled': tunEnabled,
    'tunStack': tunStack,
    'tunStrictRoute': tunStrictRoute,
    'tunAutoRoute': tunAutoRoute,
    'tunAutoDetectInterface': tunAutoDetectInterface,
    'tunSkipSystemProxy': tunSkipSystemProxy,
    'tunMtu': tunMtu,
  };

  factory KernelSettings.fromJson(Map<String, dynamic>? json) {
    int port(dynamic value, int fallback) {
      final parsed = value is num ? value.toInt() : int.tryParse('$value');
      return (parsed != null && parsed >= 1 && parsed <= 65535)
          ? parsed
          : fallback;
    }

    int clampMtu(dynamic value, int fallback) {
      final parsed = value is num ? value.toInt() : int.tryParse('$value');
      if (parsed == null) return fallback;
      return parsed.clamp(1280, 9000);
    }

    final rawStack = (json?['tunStack'] as String?)?.trim().toLowerCase();
    final stack = const {'mixed', 'system', 'gvisor'}.contains(rawStack)
        ? rawStack!
        : 'mixed';

    return KernelSettings(
      mixedEnabled: json?['mixedEnabled'] as bool? ?? true,
      mixedPort: port(json?['mixedPort'], 7890),
      socksEnabled: json?['socksEnabled'] as bool? ?? true,
      socksPort: port(json?['socksPort'], 7891),
      httpEnabled: json?['httpEnabled'] as bool? ?? true,
      httpPort: port(json?['httpPort'], 7892),
      controllerHost:
          (json?['controllerHost'] as String?)?.trim().isNotEmpty == true
          ? (json!['controllerHost'] as String).trim()
          : '127.0.0.1',
      controllerPort: port(json?['controllerPort'], 7893),
      ipv6: json?['ipv6'] as bool? ?? false,
      tunEnabled: json?['tunEnabled'] as bool? ?? false,
      tunStack: stack,
      tunStrictRoute: json?['tunStrictRoute'] as bool? ?? true,
      tunAutoRoute: json?['tunAutoRoute'] as bool? ?? true,
      tunAutoDetectInterface: json?['tunAutoDetectInterface'] as bool? ?? true,
      tunSkipSystemProxy: json?['tunSkipSystemProxy'] as bool? ?? true,
      tunMtu: clampMtu(json?['tunMtu'], 9000),
    );
  }

  /// 将内核端口设置写入配置 Map；Windows 与 Android 共用。
  void applyToMap(Map<String, dynamic> config) {
    config['mixed-port'] = mixedEnabled ? mixedPort : 0;
    config['socks-port'] = socksEnabled ? socksPort : 0;
    config['port'] = httpEnabled ? httpPort : 0;
    config['external-controller'] =
        '$controllerHost:$controllerPort';
    config['ipv6'] = ipv6;
  }

  Future<void> applyToRuntimeFile(String path) async {
    final file = File(path);
    final loaded = loadYaml(await file.readAsString());
    if (loaded is! Map) return;
    final map = <String, dynamic>{
      for (final entry in loaded.entries) '${entry.key}': _plain(entry.value),
    };
    applyToMap(map);
    await file.writeAsString(YamlWriter.write(map));
  }

  static Object? _plain(Object? value) {
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': _plain(entry.value),
      };
    }
    if (value is Iterable) return value.map(_plain).toList();
    return value;
  }
}

class KernelSettingsController extends StateNotifier<KernelSettings> {
  KernelSettingsController() : super(const KernelSettings()) {
    _load();
  }

  static const prefsKey = 'nier.kernel.settings.v1';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map && mounted) {
        state = KernelSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  Future<void> save(KernelSettings settings) async {
    state = settings;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(settings.toJson()));
    } catch (_) {}
  }

  Future<void> update(KernelSettings Function(KernelSettings) updater) =>
      save(updater(state));
}

final kernelSettingsProvider =
    StateNotifierProvider<KernelSettingsController, KernelSettings>(
  (ref) => KernelSettingsController(),
);

/// 连接前把内核设置应用到运行配置。
Future<KernelSettings> applyKernelSettingsToRuntime(String path) async {
  final settings = await kernelSettingsFromPrefs();
  await settings.applyToRuntimeFile(path);
  return settings;
}

Future<KernelSettings> kernelSettingsFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(KernelSettingsController.prefsKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return KernelSettings.fromJson(Map<String, dynamic>.from(decoded));
      }
    }
  } catch (_) {}
  return const KernelSettings();
}
