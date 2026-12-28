import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../services/app_update_service.dart';
import 'app_update_state.dart';

/// 是否允许应用启动后自动检查更新（默认关闭）。
///
/// 主代理可在 `ProviderScope.overrides` 中覆盖为 true。
final appUpdateCheckOnStartupProvider = Provider<bool>((ref) => false);

/// 当前应用版本号（来自 package_info_plus），供 UI 在检查前展示。
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return info.version;
});

/// 应用更新控制器。
final appUpdateControllerProvider =
    NotifierProvider<AppUpdateController, AppUpdateState>(
      AppUpdateController.new,
    );

class AppUpdateController extends Notifier<AppUpdateState> {
  AppUpdateController({this.checkOnStartup = false});

  /// 构造期开关；也可通过 [appUpdateCheckOnStartupProvider] 覆盖。
  final bool checkOnStartup;

  bool _busy = false;
  bool _disposed = false;
  int _generation = 0;

  AppUpdateService get _service => ref.read(appUpdateServiceProvider);

  @override
  AppUpdateState build() {
    ref.onDispose(() => _disposed = true);
    if (checkOnStartup || ref.read(appUpdateCheckOnStartupProvider)) {
      // build 返回后才允许写 state，因此放到 microtask 中执行。
      Future<void>.microtask(() {
        if (!_disposed) {
          unawaited(checkForUpdate());
        }
      });
    }
    return const AppUpdateState();
  }

  /// 手动/自动检查更新。
  Future<void> checkForUpdate({bool userInitiated = false}) async {
    if (_busy || state.isBusy) {
      return;
    }
    if (!_service.isConfigured) {
      _update(
        (current) => current.copyWith(
          status: AppUpdateStatus.error,
          error: AppUpdateErrorType.notConfigured.label,
          clearRelease: true,
          clearLatestVersion: true,
          clearAssetName: true,
          clearFilePath: true,
          clearDownloadProgress: true,
          clearTotalBytes: true,
        ),
      );
      return;
    }

    _busy = true;
    final gen = ++_generation;
    final previous = state;
    _update(
      (current) =>
          current.copyWith(status: AppUpdateStatus.checking, clearError: true),
    );
    try {
      final currentVersion =
          previous.currentVersion ?? await _readCurrentVersion();
      if (gen != _generation) return;
      debugPrint(
        '[AppUpdate] 开始检查更新（用户触发: $userInitiated，'
        '当前版本: $currentVersion）',
      );
      final release = await _service.checkForUpdate(
        currentVersion: currentVersion,
      );
      if (gen != _generation) return;
      if (release == null) {
        _update(
          (current) => current.copyWith(
            status: AppUpdateStatus.upToDate,
            currentVersion: currentVersion,
            clearLatestVersion: true,
            clearRelease: true,
            clearAssetName: true,
            clearFilePath: true,
            clearDownloadProgress: true,
            clearTotalBytes: true,
            clearError: true,
          ),
        );
        return;
      }
      final asset = Platform.isWindows
          ? release.windowsSetupAsset
          : release.androidApkAsset;
      _update(
        (current) => current.copyWith(
          status: AppUpdateStatus.available,
          currentVersion: currentVersion,
          latestVersion: release.version,
          release: release,
          releaseNotes: release.notesSummary,
          assetName: asset?.name,
          clearAssetName: asset == null,
          clearFilePath: true,
          clearDownloadProgress: true,
          clearTotalBytes: true,
          clearError: true,
        ),
      );
    } catch (error) {
      if (gen != _generation) return;
      _update(
        (current) => current.copyWith(
          status: AppUpdateStatus.error,
          error: _normalizeError(error),
        ),
      );
    } finally {
      if (gen == _generation) {
        _busy = false;
      }
    }
  }

  /// 取消当前正在进行的检查或下载，恢复到可再次发起的状态。
  void cancel() {
    if (!_busy && !state.isBusy) return;
    _generation++;
    _busy = false;
    _service.cancelActiveOperation();
    _update((current) {
      if (current.status == AppUpdateStatus.downloading) {
        return current.copyWith(
          status: current.release != null
              ? AppUpdateStatus.available
              : AppUpdateStatus.idle,
          clearDownloadProgress: true,
          receivedBytes: 0,
          clearTotalBytes: true,
          clearError: true,
        );
      }
      return current.copyWith(
        status: current.release != null
            ? AppUpdateStatus.available
            : AppUpdateStatus.idle,
        clearError: true,
      );
    });
  }

  /// 下载最新 Release 的安装包（不直接安装）。
  Future<void> downloadUpdate() async {
    final release = state.release;
    if (release == null || _busy || state.isBusy) {
      return;
    }
    _busy = true;
    final gen = ++_generation;
    _update(
      (current) => current.copyWith(
        status: AppUpdateStatus.downloading,
        downloadProgress: 0,
        receivedBytes: 0,
        clearTotalBytes: true,
        clearFilePath: true,
        clearError: true,
      ),
    );
    try {
      final result = await _service.downloadUpdate(
        release,
        onProgress: (progress) {
          if (gen != _generation) return;
          _update(
            (current) => current.copyWith(
              status: AppUpdateStatus.downloading,
              downloadProgress: progress.progress,
              clearDownloadProgress: progress.progress == null,
              receivedBytes: progress.receivedBytes,
              totalBytes: progress.totalBytes,
              clearTotalBytes: progress.totalBytes == null,
            ),
          );
        },
      );
      if (gen != _generation) return;
      final asset = Platform.isWindows
          ? release.windowsSetupAsset
          : release.androidApkAsset;
      _update(
        (current) => current.copyWith(
          status: AppUpdateStatus.ready,
          filePath: result.filePath,
          clearFilePath: result.filePath == null,
          assetName: asset?.name,
          downloadProgress: 1,
          releaseNotes: release.notesSummary,
          clearError: true,
        ),
      );
      debugPrint(
        '[AppUpdate] 下载流程结束: ${result.status.name}，'
        '文件: ${result.filePath ?? '无'}',
      );
    } catch (error) {
      if (gen != _generation) return;
      _update(
        (current) => current.copyWith(
          status: AppUpdateStatus.error,
          error: _normalizeError(error),
          clearDownloadProgress: true,
        ),
      );
    } finally {
      if (gen == _generation) {
        _busy = false;
      }
    }
  }

  /// 用系统浏览器打开 Release 页面手动下载/安装。
  Future<void> openReleasePage() async {
    final release = state.release;
    if (release == null) {
      return;
    }
    try {
      await _service.openReleasePage(release);
    } catch (error) {
      _update((current) => current.copyWith(error: _normalizeError(error)));
    }
  }

  /// 清理已下载的 APK 缓存。
  Future<int> clearCachedDownloads() async {
    if (_busy) {
      return 0;
    }
    try {
      final removed = await _service.clearCachedDownloads();
      _update(
        (current) => current.copyWith(
          filePath: null,
          clearFilePath: true,
          clearError: true,
          status: current.status == AppUpdateStatus.ready
              ? AppUpdateStatus.available
              : current.status,
        ),
      );
      return removed;
    } catch (error) {
      _update((current) => current.copyWith(error: _normalizeError(error)));
      return 0;
    }
  }

  void _update(AppUpdateState Function(AppUpdateState current) transform) {
    if (_disposed) {
      return;
    }
    try {
      state = transform(state);
    } catch (error) {
      // 控制器已销毁时忽略迟到的状态更新。
      debugPrint('[AppUpdate] 忽略状态更新: $error');
    }
  }

  Future<String> _readCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (error) {
      debugPrint('[AppUpdate] 读取应用版本失败: $error');
      return '';
    }
  }

  String _normalizeError(Object error) {
    if (error is AppUpdateException) {
      return error.message;
    }
    if (error is SocketException) {
      return AppUpdateErrorType.networkUnavailable.label;
    }
    if (error is TimeoutException) {
      return AppUpdateErrorType.networkUnavailable.label;
    }
    return AppUpdateErrorType.unknown.label;
  }
}
