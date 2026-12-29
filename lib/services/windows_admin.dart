import 'dart:io';

/// Windows 管理员权限检测与提权重启工具（供 TUN 虚拟网卡模式使用）。
class WindowsAdmin {
  WindowsAdmin._();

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

  /// 弹出 UAC 以管理员权限重新启动当前 Nier 可执行文件。
  /// 返回 true 表示已成功拉起提权进程（调用方应退出当前非提权进程）。
  static Future<bool> relaunchElevated() async {
    if (!Platform.isWindows) return false;
    try {
      final exe = Platform.resolvedExecutable.replaceAll("'", "''");
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          "Start-Process -FilePath '$exe' -Verb RunAs",
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 30));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
