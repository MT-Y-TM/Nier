import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「更好看的动画！」高级开关。
///
/// 默认关闭，避免桌面端壁纸重绘带来额外开销；开启后启用页面转场、
/// 连接圆环呼吸光晕、卡片入场等动效。
class UiMotionSettingsController extends StateNotifier<bool> {
  UiMotionSettingsController() : super(false) {
    _load();
  }

  static const String prefsKey = 'nier.ui.fancyAnimations';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getBool(prefsKey) ?? false;
      if (mounted) state = value;
    } catch (_) {
      // 保持默认关闭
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

final fancyAnimationsProvider =
    StateNotifierProvider<UiMotionSettingsController, bool>(
  (ref) => UiMotionSettingsController(),
);
