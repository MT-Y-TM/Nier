import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_paths.dart';

/// 枚举系统字体 + 管理用户选择的字体文件。
///
/// 不内置任何字体：系统字体直接使用系统 family 名称；字体文件会复制到
/// 应用的便携 data/fonts 目录，并通过 FontLoader 注册为 NierUserFont。
class SystemFontService {
  SystemFontService._();

  static List<String>? _cache;

  static Future<List<String>> listFamilies() async {
    final cached = _cache;
    if (cached != null) return cached;
    List<String> families = const [];
    try {
      if (Platform.isWindows) {
        families = await _windowsFamilies();
      } else if (Platform.isAndroid) {
        families = await _androidFamilies();
      } else if (Platform.isLinux || Platform.isMacOS) {
        families = await _unixFamilies();
      }
    } catch (_) {
      families = const [];
    }
    final unique = <String>{};
    for (final family in families) {
      final value = family.trim();
      if (value.isNotEmpty) unique.add(value);
    }
    final sorted = unique.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _cache = sorted;
    return sorted;
  }

  static Future<List<String>> _windowsFamilies() async {
    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'[Console]::OutputEncoding=[Text.Encoding]::UTF8; Add-Type -AssemblyName System.Drawing; [System.Drawing.FontFamily]::Families | ForEach-Object { $_.Name }',
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 12));
      if (result.exitCode == 0) {
        return '${result.stdout}'.split('\n');
      }
    } catch (_) {}
    // 兜底：从注册表解析字体名
    try {
      final result = await Process.run(
        'reg',
        ['query', r'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'],
        stdoutEncoding: utf8,
      );
      final families = <String>[];
      for (final line in '${result.stdout}'.split('\n')) {
        final match = RegExp(r'^\s{4}(.+?)\s+REG_SZ\s+').firstMatch(line);
        if (match == null) continue;
        var family = match.group(1)!.trim();
        family = family.replaceFirst(
          RegExp(r'\s+\((TrueType|OpenType|Type 1|All res)\)$', caseSensitive: false),
          '',
        );
        families.add(family);
      }
      return families;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> _androidFamilies() async {
    final families = <String>[];
    const paths = [
      '/system/etc/fonts.xml',
      '/product/etc/fonts.xml',
      '/system_ext/etc/fonts.xml',
    ];
    for (final path in paths) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final content = await file.readAsString();
        for (final match in RegExp(r'<family[^>]*name="([^"]+)"').allMatches(content)) {
          families.add(match.group(1)!);
        }
      } catch (_) {}
    }
    return families;
  }

  static Future<List<String>> _unixFamilies() async {
    try {
      final result = await Process.run('fc-list', [':', 'family']);
      final families = <String>[];
      for (final line in '${result.stdout}'.split('\n')) {
        for (final part in line.split(',')) {
          final value = part.trim();
          if (value.isNotEmpty) families.add(value);
        }
      }
      return families;
    } catch (_) {
      return const [];
    }
  }
}

class UserFontService {
  UserFontService._();

  static const String family = 'NierUserFont';
  static const String prefsKey = 'nier.userFont.path';

  static Future<Directory> _fontDirectory() async {
    final base = await appSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}fonts');
    await dir.create(recursive: true);
    return dir;
  }

  /// 启动时恢复上次选择的字体文件。失败时静默回退系统字体。
  static Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final path = prefs.getString(prefsKey);
      if (path == null || path.isEmpty) return;
      final file = File(path);
      if (!await file.exists()) return;
      await _loadBytes(await file.readAsBytes());
    } catch (_) {
      // 字体文件损坏/被删除时保持系统默认
    }
  }

  /// 选择字体文件：复制到便携 data/fonts，并注册为 [family]。
  static Future<String> applyFontFile(String sourcePath) async {
    final extension = _extension(sourcePath);
    final directory = await _fontDirectory();
    for (final old in directory.listSync()) {
      if (old is File) {
        try {
          await old.delete();
        } catch (_) {}
      }
    }
    final target = File('${directory.path}${Platform.pathSeparator}custom_font$extension');
    final bytes = await File(sourcePath).readAsBytes();
    await target.writeAsBytes(bytes, flush: true);
    await _loadBytes(bytes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, target.path);
    return family;
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsKey);
      final directory = await _fontDirectory();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    } catch (_) {}
  }

  static Future<void> _loadBytes(Uint8List bytes) async {
    final loader = FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  static String _extension(String path) {
    final index = path.lastIndexOf('.');
    if (index < 0) return '.ttf';
    final ext = path.substring(index).toLowerCase();
    return const {'.ttf', '.otf', '.ttc'}.contains(ext) ? ext : '.ttf';
  }
}
