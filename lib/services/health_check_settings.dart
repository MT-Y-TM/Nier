import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 测速并发数设置。
///
/// - 0：不设上限（一次性发起全部节点）
/// - 1~64：并发数
/// - 默认 1
class HealthCheckSettingsController extends StateNotifier<int> {
  HealthCheckSettingsController() : super(1) {
    _load();
  }

  static const String prefsKey = 'nier.health.concurrent';
  static const int maxConcurrency = 64;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.get(prefsKey);
      var value = 1;
      if (raw is int) {
        value = raw;
      } else if (raw is bool) {
        // 兼容旧版本的开关：开启按 20 并发，关闭按 1。
        value = raw ? 20 : 1;
      }
      if (mounted) state = value.clamp(0, maxConcurrency);
    } catch (_) {
      // 读取失败时保持默认值
    }
  }

  Future<void> setConcurrency(int value) async {
    final clamped = value.clamp(0, maxConcurrency);
    state = clamped;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefsKey, clamped);
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

final concurrentHealthCheckProvider =
    StateNotifierProvider<HealthCheckSettingsController, int>(
  (ref) => HealthCheckSettingsController(),
);

/// 供后台逻辑（例如连接后自动测速）读取当前并发数。
Future<int> healthCheckConcurrencyFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.get(HealthCheckSettingsController.prefsKey);
    if (raw is int) return raw.clamp(0, HealthCheckSettingsController.maxConcurrency);
    if (raw is bool) return raw ? 20 : 1;
  } catch (_) {
    // 读取失败按默认值
  }
  return 1;
}
