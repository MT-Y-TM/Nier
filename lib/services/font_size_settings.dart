import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全局字体缩放（40%～400%）。
class FontSizeSettingsController extends StateNotifier<double> {
  FontSizeSettingsController() : super(1) {
    _load();
  }

  static const prefsKey = 'nier.fontSize.globalScale.v1';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getDouble(prefsKey);
      if (value != null && mounted) state = value.clamp(0.4, 4.0);
    } catch (_) {
      // 保持默认
    }
  }

  Future<void> setScale(double value) async {
    state = value.clamp(0.4, 4.0);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(prefsKey, state);
    } catch (_) {}
  }
}

final fontSizeSettingsProvider =
    StateNotifierProvider<FontSizeSettingsController, double>(
  (ref) => FontSizeSettingsController(),
);
