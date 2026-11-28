import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme_settings.dart';

/// 主题设置持久化键。
const themeSettingsStorageKey = 'nier.theme.settings';

/// 亮暗模式持久化键。
const themeModeStorageKey = 'nier.theme.mode';

/// 从存储值解析 [ThemeMode]，未知值回退为跟随系统。
ThemeMode themeModeFromStorage(String? value) {
  return switch (value) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
}

/// 主题设置控制器：内存中的即时状态 + SharedPreferences 异步持久化。
///
/// 启动时自动异步读取一次存储；[load] 可重复调用，只有首次会真正执行。
class ThemeSettingsController extends StateNotifier<AppThemeSettings> {
  ThemeSettingsController({
    SharedPreferences? preferences,
    bool autoLoad = true,
  }) : _preferences = preferences,
       super(AppThemeSettings.defaults()) {
    if (autoLoad) {
      unawaited(load());
    }
  }

  SharedPreferences? _preferences;
  Future<void>? _loadFuture;
  Future<void> _writeChain = Future<void>.value();
  ThemeMode _themeMode = ThemeMode.system;
  bool _settingsTouched = false;
  bool _themeModeTouched = false;
  bool _disposed = false;

  /// 当前亮暗模式（跟随系统 / 浅色 / 深色）。
  ThemeMode get themeMode => _themeMode;

  /// 首次读取存储完成后的 Future，便于测试和启动流程等待。
  Future<void> get ready => load();

  /// 从 SharedPreferences 加载主题设置与亮暗模式。
  ///
  /// 加载期间用户已手动修改过的字段不会被旧数据覆盖。
  Future<void> load() => _loadFuture ??= _loadFromStorage();

  Future<void> _loadFromStorage() async {
    try {
      final preferences = _preferences ?? await SharedPreferences.getInstance();
      _preferences = preferences;
      if (_disposed) return;

      if (!_settingsTouched) {
        final raw = preferences.getString(themeSettingsStorageKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            state = AppThemeSettings.fromJson(
              Map<String, dynamic>.from(decoded),
            );
          }
        }
      }

      if (!_themeModeTouched) {
        _themeMode = themeModeFromStorage(
          preferences.getString(themeModeStorageKey),
        );
        _notifyThemeModeChanged();
      }
    } catch (_) {
      // 存储数据损坏或不可用时保持默认主题，不影响应用启动。
    }
  }

  /// 直接覆盖整套主题设置，并记录旧背景到最近使用列表。
  Future<void> setSettings(AppThemeSettings settings) async {
    _settingsTouched = true;
    final next = settings.rememberBackgroundsFrom(state);
    state = next;
    await _persistSettings();
  }

  /// 基于当前设置做增量更新，保留背景历史。
  Future<void> update(
    AppThemeSettings Function(AppThemeSettings current) updater,
  ) async {
    _settingsTouched = true;
    final next = updater(state).rememberBackgroundsFrom(state);
    state = next;
    await _persistSettings();
  }

  /// 切换亮暗模式；模式单独存放在 [themeModeStorageKey]。
  Future<void> setBrightnessMode(ThemeMode mode) async {
    _themeModeTouched = true;
    if (_themeMode != mode) {
      _themeMode = mode;
      _notifyThemeModeChanged();
    }
    await _enqueue(() async {
      final preferences = await _prefs();
      await preferences.setString(themeModeStorageKey, mode.name);
    });
  }

  /// 从最近使用列表中移除背景；若正在使用则加入隐藏列表。
  Future<void> removeRecentBackground(String path) async {
    _settingsTouched = true;
    final current = state;
    state = current.copyWith(
      recentBackgroundImages: current.recentBackgroundImages
          .where((item) => item.path != path)
          .toList(),
      hiddenRecentBackgroundPaths: current.backgroundImagePath == path
          ? [...current.hiddenRecentBackgroundPaths, path]
          : current.hiddenRecentBackgroundPaths,
    );
    await _persistSettings();
  }

  Future<void> _persistSettings() => _enqueue(() async {
    final preferences = await _prefs();
    await preferences.setString(
      themeSettingsStorageKey,
      jsonEncode(state.toJson()),
    );
  });

  Future<SharedPreferences> _prefs() async {
    return _preferences ??= await SharedPreferences.getInstance();
  }

  /// 串行化写入，避免连续快速操作时旧的异步写入覆盖新值。
  Future<void> _enqueue(Future<void> Function() task) {
    final next = _writeChain.then((_) => task());
    _writeChain = next.catchError((Object _) {});
    return next;
  }

  /// 状态类型是 [AppThemeSettings]，亮暗模式变化时发出新实例以通知监听者。
  void _notifyThemeModeChanged() {
    if (_disposed || !mounted) return;
    state = state.copyWith();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 主题设置。启动时由 [ThemeSettingsController] 自动从本地存储恢复。
final themeSettingsProvider =
    StateNotifierProvider<ThemeSettingsController, AppThemeSettings>(
      (ref) => ThemeSettingsController(),
    );

/// 当前亮暗模式。依赖主题设置状态，切换模式时会触发监听者重建。
final themeModeProvider = Provider<ThemeMode>((ref) {
  ref.watch(themeSettingsProvider);
  return ref.read(themeSettingsProvider.notifier).themeMode;
});
