import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 后台内存策略：应用不在前台时释放界面相关资源，只保留 VPN/内核代理能力。
class AppPerformanceSettingsController extends StateNotifier<bool> {
  AppPerformanceSettingsController() : super(true) {
    _load();
  }

  static const String releaseMemoryKey = 'nier.performance.releaseMemoryInBackground';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getBool(releaseMemoryKey) ?? true;
      if (mounted) state = value;
    } catch (_) {
      // 保持默认值
    }
  }

  Future<void> setReleaseMemoryInBackground(bool enabled) async {
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(releaseMemoryKey, enabled);
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

final releaseMemoryInBackgroundProvider =
    StateNotifierProvider<AppPerformanceSettingsController, bool>(
  (ref) => AppPerformanceSettingsController(),
);

/// 应用当前是否处于后台（用于销毁界面树、释放图片等 GUI 资源）。
final appBackgroundedProvider = StateProvider<bool>((ref) => false);

/// 临时禁止后台销毁 UI 树的引用计数（例如拉起系统相册/文件选择器期间）。
final suppressBackgroundTeardownProvider = StateProvider<int>((ref) => 0);
