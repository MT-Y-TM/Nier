import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_paths.dart';

/// 单条 MCP 调用审计日志。
class McpCallLogEntry {
  const McpCallLogEntry({
    required this.timestamp,
    required this.caller,
    required this.remote,
    required this.method,
    this.tool,
    this.argsSummary,
    required this.ok,
    this.error,
    required this.durationMs,
  });

  final DateTime timestamp;
  final String caller;
  final String remote;
  final String method;
  final String? tool;
  final String? argsSummary;
  final bool ok;
  final String? error;
  final int durationMs;

  Map<String, dynamic> toJson() => {
    'ts': timestamp.toIso8601String(),
    'caller': caller,
    'remote': remote,
    'method': method,
    if (tool != null && tool!.isNotEmpty) 'tool': tool,
    if (argsSummary != null && argsSummary!.isNotEmpty) 'args': argsSummary,
    'ok': ok,
    if (error != null && error!.isNotEmpty) 'error': error,
    'ms': durationMs,
  };

  factory McpCallLogEntry.fromJson(Map<String, dynamic> json) {
    return McpCallLogEntry(
      timestamp:
          DateTime.tryParse(json['ts'] as String? ?? '')?.toLocal() ??
          DateTime.now(),
      caller: (json['caller'] as String?) ?? 'unknown',
      remote: (json['remote'] as String?) ?? '',
      method: (json['method'] as String?) ?? '',
      tool: json['tool'] as String?,
      argsSummary: json['args'] as String?,
      ok: json['ok'] as bool? ?? true,
      error: json['error'] as String?,
      durationMs: (json['ms'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 本地 MCP 调用日志存储（JSONL），按用户配置的最大 MB 自动淘汰最早记录。
class McpLogStore {
  McpLogStore._(this._file);

  static McpLogStore? _instance;
  final File _file;
  Future<void> _serial = Future<void>.value();

  static const int minLogMb = 1;
  static const int maxLogMb = 500;
  static const int defaultLogMb = 10;

  static Future<McpLogStore> instance() async {
    if (_instance != null) return _instance!;
    final base = await appSupportDirectory();
    final dir = Directory(p.join(base.path, 'mcp'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final store = McpLogStore._(File(p.join(dir.path, 'calls.log')));
    _instance = store;
    return store;
  }

  Future<T> _runSerial<T>(Future<T> Function() action) {
    final next = _serial.then((_) => action(), onError: (_) => action());
    _serial = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// 追加一条日志；超出 `maxMb`（1..500）时先删掉最早的日志行再写入新日志。
  Future<void> append(McpCallLogEntry entry, {required int maxMb}) {
    final limitBytes = maxMb.clamp(minLogMb, maxLogMb) * 1024 * 1024;
    return _runSerial(() async {
      final line = '${jsonEncode(entry.toJson())}\n';
      final newBytes = utf8.encode(line);
      if (newBytes.length >= limitBytes) {
        await _file.writeAsBytes(newBytes, flush: false);
        return;
      }

      if (!await _file.exists()) {
        await _file.parent.create(recursive: true);
        await _file.writeAsBytes(newBytes, flush: false);
        return;
      }

      final currentLength = await _file.length();
      if (currentLength + newBytes.length <= limitBytes) {
        await _file.writeAsBytes(
          newBytes,
          mode: FileMode.append,
          flush: false,
        );
        return;
      }

      await _trimAndWrite(limitBytes: limitBytes, newBytes: newBytes);
    });
  }

  /// 立即按新的上限裁剪旧日志（用于用户在设置里调小最大 MB 时）。
  Future<void> enforceLimit({required int maxMb}) {
    final limitBytes = maxMb.clamp(minLogMb, maxLogMb) * 1024 * 1024;
    return _runSerial(() async {
      if (!await _file.exists()) return;
      final currentLength = await _file.length();
      if (currentLength <= limitBytes) return;
      await _trimAndWrite(limitBytes: limitBytes, newBytes: const []);
    });
  }

  Future<void> _trimAndWrite({
    required int limitBytes,
    required List<int> newBytes,
  }) async {
    final budget = (limitBytes - newBytes.length).clamp(0, limitBytes);
    final raw = await _file.readAsBytes();
    if (budget == 0) {
      await _file.writeAsBytes(newBytes, flush: false);
      return;
    }
    // 从末尾保留不超过 budget 字节的内容，并跳过半行以确保剩余每一行都是完整 JSON。
    var start = raw.length - budget;
    if (start < 0) start = 0;
    if (start > 0) {
      while (start < raw.length && raw[start] != 0x0A /* \n */) {
        start++;
      }
      if (start < raw.length && raw[start] == 0x0A) {
        start++;
      }
    }
    final kept = raw.sublist(start);
    final sink = _file.openWrite(mode: FileMode.write);
    if (kept.isNotEmpty) sink.add(kept);
    if (newBytes.isNotEmpty) sink.add(newBytes);
    await sink.close();
  }

  Future<int> sizeBytes() async {
    try {
      if (!await _file.exists()) return 0;
      return await _file.length();
    } catch (_) {
      return 0;
    }
  }

  /// 读取最近的若干条调用日志（按时间倒序，最新在前）。
  Future<List<McpCallLogEntry>> readRecent({int limit = 150}) async {
    if (!await _file.exists()) return const [];
    try {
      final length = await _file.length();
      // 最多读取末尾 512 KB 用于界面预览，避免超大日志卡顿。
      const maxPreviewBytes = 512 * 1024;
      String text;
      if (length <= maxPreviewBytes) {
        text = await _file.readAsString();
      } else {
        final raf = await _file.open();
        try {
          await raf.setPosition(length - maxPreviewBytes);
          final bytes = await raf.read(maxPreviewBytes);
          text = utf8.decode(bytes, allowMalformed: true);
          final firstNewline = text.indexOf('\n');
          if (firstNewline >= 0) {
            text = text.substring(firstNewline + 1);
          }
        } finally {
          await raf.close();
        }
      }
      final lines = const LineSplitter().convert(text);
      final entries = <McpCallLogEntry>[];
      for (var i = lines.length - 1; i >= 0 && entries.length < limit; i--) {
        final line = lines[i].trim();
        if (line.isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map<String, dynamic>) {
            entries.add(McpCallLogEntry.fromJson(decoded));
          } else if (decoded is Map) {
            entries.add(
              McpCallLogEntry.fromJson(Map<String, dynamic>.from(decoded)),
            );
          }
        } catch (_) {}
      }
      return entries;
    } catch (_) {
      return const [];
    }
  }

  Future<void> clear() {
    return _runSerial(() async {
      if (await _file.exists()) {
        await _file.delete();
      }
    });
  }
}
