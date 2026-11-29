import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 测速性能设置：并发测速可以显著加快大量节点的延迟检测，
/// 但低端设备上可能带来更高的瞬时负载。
class HealthCheckSettingsController extends StateNotifier<bool> {
  HealthCheckSettingsController() : super(true) {
    _load();
  }

  static const String prefsKey = 'nier.health.concurrent';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(prefsKey) ?? true;
      if (mounted) state = enabled;
    } catch (_) {
      // 读取失败时保持默认开启
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, enabled);
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

final concurrentHealthCheckProvider =
    StateNotifierProvider<HealthCheckSettingsController, bool>(
  (ref) => HealthCheckSettingsController(),
);

/// 供后台逻辑（例如连接后自动测速）读取当前并发数：开启 20，关闭 1。
Future<int> healthCheckConcurrencyFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(HealthCheckSettingsController.prefsKey) ?? true;
    return enabled ? 20 : 1;
  } catch (_) {
    return 20;
  }
}
