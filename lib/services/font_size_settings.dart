import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 可分别调整的页面（与 MainShell 的六个 Tab 一一对应）。
const fontSizePageIds = <String>[
  'home',
  'proxies',
  'connections',
  'logs',
  'overrides',
  'settings',
];

const fontSizePageLabels = <String, String>{
  'home': '首页',
  'proxies': '代理',
  'connections': '连接',
  'logs': '日志',
  'overrides': '覆写',
  'settings': '设置',
};

class FontSizeSettings {
  const FontSizeSettings({
    this.globalScale = 1,
    this.pageScales = const {},
    this.textScales = const {},
    this.buttonX,
    this.buttonY,
    this.superCustomFontMode = false,
  });

  final double globalScale;
  final Map<String, double> pageScales;
  final Map<String, Map<String, double>> textScales;
  final double? buttonX;
  final double? buttonY;
  final bool superCustomFontMode;

  bool pageLocked(String pageId) => pageScales.containsKey(pageId);

  /// 页面被用户调整过时视为锁定，使用绝对值；否则跟随全局字体大小。
  double effectivePageScale(String pageId) =>
      pageScales[pageId] ?? globalScale;

  bool textLocked(String pageId, String text) =>
      textScales[pageId]?.containsKey(text) ?? false;

  /// 单条文字被调整过后使用绝对值，不再受全局/页面大小影响。
  double effectiveTextScale(String pageId, String text) =>
      textScales[pageId]?[text] ?? effectivePageScale(pageId);

  FontSizeSettings copyWith({
    double? globalScale,
    Map<String, double>? pageScales,
    Map<String, Map<String, double>>? textScales,
    double? buttonX,
    double? buttonY,
    bool? superCustomFontMode,
    bool clearButtonPosition = false,
  }) {
    return FontSizeSettings(
      globalScale: globalScale ?? this.globalScale,
      pageScales: pageScales ?? this.pageScales,
      textScales: textScales ?? this.textScales,
      buttonX: clearButtonPosition ? null : (buttonX ?? this.buttonX),
      buttonY: clearButtonPosition ? null : (buttonY ?? this.buttonY),
      superCustomFontMode:
          superCustomFontMode ?? this.superCustomFontMode,
    );
  }

  Map<String, dynamic> toJson() => {
    'globalScale': globalScale,
    'pageScales': pageScales,
    'textScales': textScales,
    if (buttonX != null) 'buttonX': buttonX,
    if (buttonY != null) 'buttonY': buttonY,
    'superCustomFontMode': superCustomFontMode,
  };

  factory FontSizeSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const FontSizeSettings();
    final pageScales = <String, double>{};
    final rawPageScales = json['pageScales'];
    if (rawPageScales is Map) {
      for (final entry in rawPageScales.entries) {
        final value = (entry.value as num?)?.toDouble();
        if (value != null) pageScales['${entry.key}'] = value.clamp(0.4, 4.0);
      }
    }
    final textScales = <String, Map<String, double>>{};
    final rawTextScales = json['textScales'];
    if (rawTextScales is Map) {
      for (final page in rawTextScales.entries) {
        final rawMap = page.value;
        if (rawMap is! Map) continue;
        final values = <String, double>{};
        for (final entry in rawMap.entries) {
          final value = (entry.value as num?)?.toDouble();
          if (value != null) values['${entry.key}'] = value.clamp(0.4, 4.0);
        }
        if (values.isNotEmpty) textScales['${page.key}'] = values;
      }
    }
    return FontSizeSettings(
      globalScale: (json['globalScale'] as num?)?.toDouble().clamp(0.4, 4.0) ?? 1,
      pageScales: pageScales,
      textScales: textScales,
      buttonX: (json['buttonX'] as num?)?.toDouble(),
      buttonY: (json['buttonY'] as num?)?.toDouble(),
      superCustomFontMode: json['superCustomFontMode'] as bool? ?? false,
    );
  }
}

class FontSizeSettingsController extends StateNotifier<FontSizeSettings> {
  FontSizeSettingsController() : super(const FontSizeSettings()) {
    _load();
  }

  static const prefsKey = 'nier.fontSize.settings.v1';

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        if (mounted) {
          state = FontSizeSettings.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {
      // 保持默认
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(state.toJson()));
    } catch (_) {}
  }

  Future<void> setGlobalScale(double value) async {
    state = state.copyWith(globalScale: value.clamp(0.4, 4.0));
    await _save();
  }

  Future<void> setPageScale(String pageId, double value) async {
    final scales = Map<String, double>.from(state.pageScales);
    scales[pageId] = value.clamp(0.4, 4.0);
    state = state.copyWith(pageScales: scales);
    await _save();
  }

  Future<void> clearPageScale(String pageId) async {
    final scales = Map<String, double>.from(state.pageScales)..remove(pageId);
    state = state.copyWith(pageScales: scales);
    await _save();
  }

  Future<void> setTextScale(String pageId, String text, double value) async {
    final all = {
      for (final entry in state.textScales.entries)
        entry.key: Map<String, double>.from(entry.value),
    };
    final pageMap = all.putIfAbsent(pageId, () => <String, double>{});
    pageMap[text] = value.clamp(0.4, 4.0);
    state = state.copyWith(textScales: all);
    await _save();
  }

  Future<void> clearTextScale(String pageId, String text) async {
    final all = {
      for (final entry in state.textScales.entries)
        entry.key: Map<String, double>.from(entry.value),
    };
    final pageMap = all[pageId];
    if (pageMap != null) {
      pageMap.remove(text);
      if (pageMap.isEmpty) all.remove(pageId);
    }
    state = state.copyWith(textScales: all);
    await _save();
  }

  Future<void> setButtonPosition(double x, double y) async {
    state = state.copyWith(buttonX: x, buttonY: y);
    await _save();
  }

  Future<void> setSuperCustomFontMode(bool enabled) async {
    state = state.copyWith(superCustomFontMode: enabled);
    await _save();
  }
}

final fontSizeSettingsProvider =
    StateNotifierProvider<FontSizeSettingsController, FontSizeSettings>(
  (ref) => FontSizeSettingsController(),
);
