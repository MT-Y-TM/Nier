import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

/// Windows 单实例锁与版本冲突检测。
///
/// 通过用户级 `%LOCALAPPDATA%\Nier\instance.json` 记录当前运行实例的
/// 本地回环端口、PID 与版本号（跨绿色版目录同样生效）：
/// - 若已存在**同版本**实例：发送激活请求唤醒已有窗口，当前进程退出；
/// - 若已存在**不同版本**实例：弹出提示框要求先关闭旧实例，当前进程退出；
/// - 若无存活实例：接管锁文件并启动本地激活监听。
class SingleInstanceGuard {
  SingleInstanceGuard._();

  static HttpServer? _server;
  static File? _lockFile;
  static void Function()? _onActivate;

  static Future<File> _resolveLockFile() async {
    final localAppData = Platform.environment['LOCALAPPDATA'] ??
        Platform.environment['APPDATA'] ??
        Directory.systemTemp.path;
    final dir = Directory(p.join(localAppData, 'Nier'));
    await dir.create(recursive: true);
    return File(p.join(dir.path, 'instance.json'));
  }

  /// 注册被其他同版本实例唤醒时的回调。
  static set onActivate(void Function()? callback) {
    _onActivate = callback;
  }

  /// 启动时检查是否已有实例在运行。
  /// 返回 `true` 表示当前进程可以继续启动；返回 `false` 表示应立即退出。
  /// 当 [waitForPrevious] 为 `true`（例如提权重启）时，会先等待旧实例释放锁再继续。
  static Future<bool> ensureSingleInstance({
    bool waitForPrevious = false,
    int? waitPid,
  }) async {
    if (!Platform.isWindows) return true;

    String currentVersion = '0.0.0';
    try {
      final info = await PackageInfo.fromPlatform();
      currentVersion = info.version;
    } catch (_) {}

    final lockFile = await _resolveLockFile();
    _lockFile = lockFile;

    if (waitForPrevious) {
      await _waitForPreviousExit(lockFile, waitPid: waitPid);
    }

    if (await lockFile.exists()) {
      try {
        final raw = await lockFile.readAsString();
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final port = (data['port'] as num?)?.toInt() ?? 0;
        final runningVersion = (data['version'] as String?) ?? '';
        if (port > 0) {
          final aliveVersion = await _probeInstance(port);
          if (aliveVersion != null) {
            final effectiveRunning =
                aliveVersion.isNotEmpty ? aliveVersion : runningVersion;
            if (effectiveRunning == currentVersion) {
              await _activateInstance(port);
            } else {
              await _showVersionConflictDialog(
                runningVersion: effectiveRunning,
                currentVersion: currentVersion,
              );
            }
            return false;
          }
        }
      } catch (e) {
        debugPrint('[SingleInstance] stale lock ignored: $e');
      }
    }

    await _startServer(lockFile, currentVersion);
    return true;
  }

  /// 等待提权重启前的旧实例释放锁文件并退出，避免新进程被自身单实例锁拦截。
  static Future<void> _waitForPreviousExit(
    File lockFile, {
    int? waitPid,
  }) async {
    for (var i = 0; i < 40; i++) {
      if (!await lockFile.exists()) return;
      try {
        final raw = await lockFile.readAsString();
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final lockPid = (data['pid'] as num?)?.toInt();
        final port = (data['port'] as num?)?.toInt() ?? 0;
        if (waitPid != null && lockPid != null && lockPid != waitPid) {
          return;
        }
        if (port <= 0) return;
        final alive = await _probeInstance(port);
        if (alive == null) return;
      } catch (_) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }

  static Future<String?> _probeInstance(int port) async {
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 450);
      final req = await client
          .getUrl(Uri.parse('http://127.0.0.1:$port/ping'))
          .timeout(const Duration(milliseconds: 600));
      final res = await req.close().timeout(const Duration(milliseconds: 600));
      if (res.statusCode != 200) return null;
      final body = await utf8.decoder.bind(res).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      if (json['app'] != 'nier') return null;
      return (json['version'] as String?) ?? '';
    } catch (_) {
      return null;
    } finally {
      client?.close(force: true);
    }
  }

  static Future<void> _activateInstance(int port) async {
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 500);
      final req = await client
          .postUrl(Uri.parse('http://127.0.0.1:$port/activate'))
          .timeout(const Duration(milliseconds: 600));
      final res = await req.close().timeout(const Duration(milliseconds: 600));
      await res.drain<void>();
    } catch (_) {
      // 忽略激活失败
    } finally {
      client?.close(force: true);
    }
  }

  static Future<void> _showVersionConflictDialog({
    required String runningVersion,
    required String currentVersion,
  }) async {
    final msg = '检测到另一个版本的 Nier（v$runningVersion）正在运行。\n\n'
        '请先完全退出正在运行的版本，再启动当前版本（v$currentVersion）。';
    try {
      await Process.run('powershell', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        "Add-Type -AssemblyName PresentationFramework; "
            "[System.Windows.MessageBox]::Show('$msg', 'Nier 已在运行', 'OK', 'Warning')",
      ]);
    } catch (_) {
      // 兜底忽略
    }
  }

  static Future<void> _startServer(File lockFile, String version) async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      server.listen((request) async {
        if (request.uri.path == '/ping') {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'app': 'nier', 'version': version}));
          await request.response.close();
          return;
        }
        if (request.uri.path == '/activate') {
          _onActivate?.call();
          request.response
            ..statusCode = HttpStatus.ok
            ..write('ok');
          await request.response.close();
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      await lockFile.writeAsString(
        jsonEncode({
          'pid': pid,
          'port': server.port,
          'version': version,
        }),
      );
    } catch (e) {
      debugPrint('[SingleInstance] server bind failed: $e');
    }
  }

  static Future<void> dispose() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
    final lockFile = _lockFile;
    _lockFile = null;
    if (lockFile != null) {
      try {
        if (await lockFile.exists()) {
          final data =
              jsonDecode(await lockFile.readAsString()) as Map<String, dynamic>;
          if ((data['pid'] as num?)?.toInt() == pid) {
            await lockFile.delete();
          }
        }
      } catch (_) {}
    }
  }
}
