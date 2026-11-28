import '../../models/update_release.dart';
import '../../services/app_update_service.dart';

/// 应用更新流程状态。
enum AppUpdateStatus {
  /// 尚未检查。
  idle,

  /// 正在请求 GitHub Release。
  checking,

  /// 已是最新版本。
  upToDate,

  /// 有新版本可下载。
  available,

  /// 正在下载 APK。
  downloading,

  /// 下载完成，等待用户手动安装。
  ready,

  /// 检查或下载失败。
  error,
}

/// 更新模块的不可变状态模型。
class AppUpdateState {
  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.currentVersion,
    this.latestVersion,
    this.releaseNotes = '',
    this.release,
    this.downloadProgress,
    this.receivedBytes = 0,
    this.totalBytes,
    this.assetName,
    this.filePath,
    this.error,
  });

  const AppUpdateState.idle() : this();

  final AppUpdateStatus status;

  /// 当前应用版本（来自 package_info_plus）。
  final String? currentVersion;

  /// GitHub 上最新版本号。
  final String? latestVersion;

  /// 已截断的更新日志。
  final String releaseNotes;

  /// 最新 Release 原始信息，供打开 Release 页面等操作使用。
  final UpdateRelease? release;

  /// 0..1；总大小未知时为 null。
  final double? downloadProgress;

  final int receivedBytes;
  final int? totalBytes;

  /// 选中下载的 APK 资产名。
  final String? assetName;

  /// 下载完成后的 APK 本地路径。
  final String? filePath;

  /// 中文错误提示。
  final String? error;

  bool get isChecking => status == AppUpdateStatus.checking;

  bool get isDownloading => status == AppUpdateStatus.downloading;

  bool get isBusy => isChecking || isDownloading;

  bool get hasUpdate => release != null;

  bool get isReady => status == AppUpdateStatus.ready && filePath != null;

  int? get downloadPercent {
    final progress = downloadProgress;
    return progress == null ? null : (progress * 100).round();
  }

  String get downloadSizeLabel {
    final total = totalBytes;
    final received = formatBytes(receivedBytes);
    if (total == null || total <= 0) {
      return received;
    }
    return '$received / ${formatBytes(total)}';
  }

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    String? currentVersion,
    bool clearCurrentVersion = false,
    String? latestVersion,
    bool clearLatestVersion = false,
    String? releaseNotes,
    UpdateRelease? release,
    bool clearRelease = false,
    double? downloadProgress,
    bool clearDownloadProgress = false,
    int? receivedBytes,
    int? totalBytes,
    bool clearTotalBytes = false,
    String? assetName,
    bool clearAssetName = false,
    String? filePath,
    bool clearFilePath = false,
    String? error,
    bool clearError = false,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      currentVersion: clearCurrentVersion
          ? null
          : (currentVersion ?? this.currentVersion),
      latestVersion: clearLatestVersion
          ? null
          : (latestVersion ?? this.latestVersion),
      releaseNotes: releaseNotes ?? this.releaseNotes,
      release: clearRelease ? null : (release ?? this.release),
      downloadProgress: clearDownloadProgress
          ? null
          : (downloadProgress ?? this.downloadProgress),
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: clearTotalBytes ? null : (totalBytes ?? this.totalBytes),
      assetName: clearAssetName ? null : (assetName ?? this.assetName),
      filePath: clearFilePath ? null : (filePath ?? this.filePath),
      error: clearError ? null : (error ?? this.error),
    );
  }

  @override
  String toString() =>
      'AppUpdateState(status: ${status.name}, current: $currentVersion, '
      'latest: $latestVersion, progress: $downloadProgress, error: $error)';
}
