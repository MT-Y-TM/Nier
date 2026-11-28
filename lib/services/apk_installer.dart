import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';

/// 调用系统安装器的结果。
enum ApkInstallStatus {
  /// 已拉起系统安装器。
  launched,

  /// 系统未授予「安装未知应用」权限，需要用户先去设置中授权。
  permissionRequired,

  /// 拉起安装器失败。
  failed,
}

/// 通过系统安装器安装已下载的 APK。
///
/// 使用 open_filex 共享 APK（插件自带 FileProvider），并在安装前检查
/// Android 8.0+ 的「安装未知应用」权限。
class ApkInstaller {
  static const MethodChannel _channel = MethodChannel('nier/core');

  Future<bool> canInstall() async {
    try {
      return await _channel.invokeMethod<bool>('canInstallApk') ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    try {
      await _channel.invokeMethod('openInstallPermissionSettings');
    } catch (_) {
      // 打开设置失败时由安装结果提示用户
    }
  }

  Future<ApkInstallStatus> install(String path) async {
    if (!await canInstall()) {
      return ApkInstallStatus.permissionRequired;
    }
    try {
      final result = await OpenFilex.open(path);
      if (result.type == ResultType.done) {
        return ApkInstallStatus.launched;
      }
      return ApkInstallStatus.failed;
    } catch (_) {
      return ApkInstallStatus.failed;
    }
  }
}


/// 系统安装器（默认实现）。
final apkInstallerProvider = Provider<ApkInstaller>((ref) => ApkInstaller());
