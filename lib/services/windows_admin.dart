import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Windows 管理员权限检测、提权重启与最高权限开机自启工具（供 TUN 虚拟网卡模式使用）。
class WindowsAdmin {
  WindowsAdmin._();

  /// 提权重启标记：用于告知新进程等待旧进程释放单实例锁，并防止 UAC 取消后无限循环。
  static const elevatedRelaunchArg = '--elevated-relaunch';

  /// 旧进程 PID 参数前缀。
  static const waitPidArgPrefix = '--wait-pid=';

  /// Windows 任务计划程序中的开机自启任务名。
  static const scheduledTaskName = 'Nier';

  /// 检查当前 Nier 进程是否以管理员权限运行。
  static Future<bool> isAdmin() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          r'([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)',
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 6));
      return result.stdout.toString().trim().toLowerCase() == 'true';
    } catch (_) {
      return false;
    }
  }

  /// 从启动参数中解析 `--wait-pid=<pid>`。
  static int? parseWaitPid(List<String> args) {
    for (final arg in args) {
      if (arg.startsWith(waitPidArgPrefix)) {
        return int.tryParse(arg.substring(waitPidArgPrefix.length));
      }
    }
    return null;
  }

  static String _psSingleQuote(String value) => value.replaceAll("'", "''");

  static String _quoteCmdArg(String arg) {
    if (!arg.contains(' ') && !arg.contains('\t') && !arg.contains('"')) {
      return arg;
    }
    return '"${arg.replaceAll('"', r'\"')}"';
  }

  /// 弹出 UAC 以管理员权限重新启动当前 Nier 可执行文件。
  /// 会自动附带 `--elevated-relaunch` 与 `--wait-pid=<pid>`，避免被单实例锁拦截。
  /// 返回 true 表示已成功拉起提权进程（调用方应释放单实例锁并退出当前非提权进程）。
  static Future<bool> relaunchElevated({
    List<String> extraArgs = const [],
  }) async {
    if (!Platform.isWindows) return false;
    try {
      final exePath = Platform.resolvedExecutable;
      final workDir = p.dirname(exePath);
      final filteredArgs = extraArgs
          .where(
            (a) =>
                a != elevatedRelaunchArg && !a.startsWith(waitPidArgPrefix),
          )
          .toList();
      final launchArgs = <String>[
        ...filteredArgs,
        elevatedRelaunchArg,
        '$waitPidArgPrefix$pid',
      ];
      final argExpr = launchArgs
          .map((a) => "'${_psSingleQuote(_quoteCmdArg(a))}'")
          .join(', ');
      final command = "Start-Process -FilePath '${_psSingleQuote(exePath)}' "
          "-WorkingDirectory '${_psSingleQuote(workDir)}' "
          "-ArgumentList @($argExpr) -Verb RunAs";

      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-WindowStyle',
          'Hidden',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          command,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 60));
      if (result.exitCode != 0) {
        debugPrint(
          '[WindowsAdmin] relaunchElevated failed (${result.exitCode}): ${result.stderr}',
        );
      }
      return result.exitCode == 0;
    } catch (e) {
      debugPrint('[WindowsAdmin] relaunchElevated error: $e');
      return false;
    }
  }

  /// 检查最高权限开机自启计划任务是否存在。
  static Future<bool> isElevatedTaskEnabled() async {
    if (!Platform.isWindows) return false;
    try {
      final result = await Process.run(
        'schtasks.exe',
        ['/Query', '/TN', scheduledTaskName],
        runInShell: false,
      ).timeout(const Duration(seconds: 6));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// 创建/更新登录时以最高权限（Highest，不弹 UAC）启动 Nier 的计划任务。
  /// 需要管理员权限才能创建成功。
  static Future<bool> enableElevatedTask({
    List<String> args = const ['--autostart'],
  }) async {
    if (!Platform.isWindows) return false;
    try {
      final exePath = Platform.resolvedExecutable;
      final workDir = p.dirname(exePath);
      final argsStr = args.map(_quoteCmdArg).join(' ');
      final command =
          "\$action = New-ScheduledTaskAction -Execute '${_psSingleQuote(exePath)}' "
          "-Argument '${_psSingleQuote(argsStr)}' "
          "-WorkingDirectory '${_psSingleQuote(workDir)}'; "
          "\$trigger = New-ScheduledTaskTrigger -AtLogOn; "
          "\$principal = New-ScheduledTaskPrincipal -UserId \"\$env:USERDOMAIN\\\$env:USERNAME\" "
          "-LogonType Interactive -RunLevel Highest; "
          "\$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries "
          "-DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) "
          "-MultipleInstances IgnoreNew; "
          "Register-ScheduledTask -TaskName '${_psSingleQuote(scheduledTaskName)}' "
          "-Action \$action -Trigger \$trigger -Principal \$principal "
          "-Settings \$settings -Force | Out-Null";
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-WindowStyle',
          'Hidden',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          command,
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 15));
      if (result.exitCode != 0) {
        debugPrint(
          '[WindowsAdmin] enableElevatedTask failed (${result.exitCode}): ${result.stderr}',
        );
      }
      return result.exitCode == 0;
    } catch (e) {
      debugPrint('[WindowsAdmin] enableElevatedTask error: $e');
      return false;
    }
  }

  /// 删除最高权限开机自启计划任务（不存在时也返回 true）。
  static Future<bool> disableElevatedTask() async {
    if (!Platform.isWindows) return true;
    try {
      final exists = await isElevatedTaskEnabled();
      if (!exists) return true;
      final result = await Process.run(
        'schtasks.exe',
        ['/Delete', '/TN', scheduledTaskName, '/F'],
        runInShell: false,
      ).timeout(const Duration(seconds: 10));
      if (result.exitCode != 0) {
        debugPrint(
          '[WindowsAdmin] disableElevatedTask failed (${result.exitCode}): ${result.stderr}',
        );
      }
      return result.exitCode == 0;
    } catch (e) {
      debugPrint('[WindowsAdmin] disableElevatedTask error: $e');
      return false;
    }
  }
}
