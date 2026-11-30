import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 高级自动化设置：定时切换最低延迟节点、定时刷新订阅。
class AutomationSettings {
  const AutomationSettings({
    this.autoSwitchEnabled = false,
    this.autoSwitchIntervalMinutes = 30,
    this.subscriptionRefreshEnabled = false,
    this.subscriptionRefreshIntervalHours = 6,
    this.subscriptionRefreshUseProxy = true,
  });

  final bool autoSwitchEnabled;
  final int autoSwitchIntervalMinutes;
  final bool subscriptionRefreshEnabled;
  final int subscriptionRefreshIntervalHours;
  final bool subscriptionRefreshUseProxy;

  AutomationSettings copyWith({
    bool? autoSwitchEnabled,
    int? autoSwitchIntervalMinutes,
    bool? subscriptionRefreshEnabled,
    int? subscriptionRefreshIntervalHours,
    bool? subscriptionRefreshUseProxy,
  }) {
    return AutomationSettings(
      autoSwitchEnabled: autoSwitchEnabled ?? this.autoSwitchEnabled,
      autoSwitchIntervalMinutes:
          autoSwitchIntervalMinutes ?? this.autoSwitchIntervalMinutes,
      subscriptionRefreshEnabled:
          subscriptionRefreshEnabled ?? this.subscriptionRefreshEnabled,
      subscriptionRefreshIntervalHours:
          subscriptionRefreshIntervalHours ?? this.subscriptionRefreshIntervalHours,
      subscriptionRefreshUseProxy:
          subscriptionRefreshUseProxy ?? this.subscriptionRefreshUseProxy,
    );
  }

  Map<String, dynamic> toJson() => {
        'autoSwitchEnabled': autoSwitchEnabled,
        'autoSwitchIntervalMinutes': autoSwitchIntervalMinutes,
        'subscriptionRefreshEnabled': subscriptionRefreshEnabled,
        'subscriptionRefreshIntervalHours': subscriptionRefreshIntervalHours,
        'subscriptionRefreshUseProxy': subscriptionRefreshUseProxy,
      };

  factory AutomationSettings.fromJson(Map<String, dynamic> json) {
    return AutomationSettings(
      autoSwitchEnabled: json['autoSwitchEnabled'] as bool? ?? false,
      autoSwitchIntervalMinutes:
          (json['autoSwitchIntervalMinutes'] as num?)?.toInt() ?? 30,
      subscriptionRefreshEnabled:
          json['subscriptionRefreshEnabled'] as bool? ?? false,
      subscriptionRefreshIntervalHours:
          (json['subscriptionRefreshIntervalHours'] as num?)?.toInt() ?? 6,
      subscriptionRefreshUseProxy:
          json['subscriptionRefreshUseProxy'] as bool? ?? true,
    );
  }
}

class AutomationSettingsController extends StateNotifier<AutomationSettings> {
  AutomationSettingsController() : super(const AutomationSettings()) {
    _load();
  }

  static const String prefsKey = 'nier.automation.v1';

  Future<void> _load() async {
    final settings = await automationSettingsFromPrefs();
    if (mounted) state = settings;
  }

  Future<void> save(AutomationSettings settings) async {
    state = settings;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(settings.toJson()));
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

final automationSettingsProvider =
    StateNotifierProvider<AutomationSettingsController, AutomationSettings>(
  (ref) => AutomationSettingsController(),
);

Future<AutomationSettings> automationSettingsFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AutomationSettingsController.prefsKey);
    if (raw == null || raw.isEmpty) return const AutomationSettings();
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return AutomationSettings.fromJson(decoded);
    }
  } catch (_) {
    // 读取失败按默认值
  }
  return const AutomationSettings();
}
