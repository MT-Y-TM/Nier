import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/update_release.dart';
import '../providers.dart';
import 'app_paths.dart';
import 'atom_release_parser.dart';

/// 下载进度快照。
class UpdateDownloadProgress {
  const UpdateDownloadProgress({
    required this.receivedBytes,
    this.totalBytes,
    this.speedBytesPerSecond = 0,
  });

  final int receivedBytes;
  final int? totalBytes;
  final double speedBytesPerSecond;

  /// 0..1；总大小未知时为 null。
  double? get progress {
    final total = totalBytes;
    if (total == null || total <= 0) {
      return null;
    }
    return (receivedBytes / total).clamp(0.0, 1.0).toDouble();
  }

  int? get percent {
    final value = progress;
    return value == null ? null : (value * 100).round();
  }

  String get receivedLabel => formatBytes(receivedBytes);

  String? get totalLabel {
    final total = totalBytes;
    return total == null || total <= 0 ? null : formatBytes(total);
  }

  String get speedLabel => formatSpeed(speedBytesPerSecond);
}

/// 安装（实际上只是下载完成）结果状态。
///
/// nier 不修改 AndroidManifest、也不使用 FileProvider，因此不能在应用内
/// 拉起系统安装器；下载完成后由 UI 引导用户打开 Release 页面手动安装。
enum UpdateInstallStatus {
  /// 已下载并通过完整性校验，可在文件管理器中找到该 APK。
  downloaded,

  /// 复用了缓存目录中已有的、完整性校验通过的 APK。
  reusedDownload,

  /// 已打开（或应当打开）Release 网页。
  openedReleasePage,
}

/// 下载结果。服务不直接安装，只返回文件路径与提示文案。
class UpdateInstallResult {
  const UpdateInstallResult({
    required this.status,
    this.filePath,
    this.message,
  });

  final UpdateInstallStatus status;
  final String? filePath;
  final String? message;
}

/// 更新流程中的错误类型，[label] 为中文提示。
enum AppUpdateErrorType {
  notConfigured,
  noPublishedRelease,
  networkUnavailable,
  serviceUnavailable,
  missingAndroidAsset,
  missingWindowsAsset,
  downloadFailed,
  integrityMismatch,
  openReleasePageFailed,
  unknown,
}

extension AppUpdateErrorLabel on AppUpdateErrorType {
  String get label {
    return switch (this) {
      AppUpdateErrorType.notConfigured => '更新源未配置',
      AppUpdateErrorType.noPublishedRelease => '尚未发布可用版本',
      AppUpdateErrorType.networkUnavailable => '网络不可用，请检查网络后重试',
      AppUpdateErrorType.serviceUnavailable => '更新服务暂时不可用，请稍后重试',
      AppUpdateErrorType.missingAndroidAsset => '该版本没有可用的 Android APK',
      AppUpdateErrorType.missingWindowsAsset => '该版本没有可用的 Windows 安装包',
      AppUpdateErrorType.downloadFailed => '安装包下载失败，请重试',
      AppUpdateErrorType.integrityMismatch => '安装包下载不完整，请重试',
      AppUpdateErrorType.openReleasePageFailed => '无法打开 Release 页面',
      AppUpdateErrorType.unknown => '更新失败，请稍后重试',
    };
  }
}

/// 更新模块统一异常。
class AppUpdateException implements Exception {
  const AppUpdateException(this.type, {this.statusCode, this.details});

  final AppUpdateErrorType type;
  final int? statusCode;
  final String? details;

  String get message {
    final detail = details?.trim();
    if (detail == null || detail.isEmpty) {
      return type.label;
    }
    return '${type.label}：$detail';
  }

  @override
  String toString() => 'AppUpdateException(${type.name}): $message';
}

/// 应用更新服务抽象，方便测试与替换更新源。
abstract class AppUpdateService {
  /// 是否已配置 GitHub owner/repo。
  bool get isConfigured;

  /// 查询最新 Release；已是最新时返回 null。
  Future<UpdateRelease?> checkForUpdate({required String currentVersion});

  /// 下载 APK 到缓存目录，不直接安装。
  Future<UpdateInstallResult> downloadUpdate(
    UpdateRelease release, {
    void Function(UpdateDownloadProgress progress)? onProgress,
  });

  /// 用系统浏览器打开 Release 页面。
  Future<void> openReleasePage(UpdateRelease release);

  /// 清理缓存目录中已下载的 APK / 临时文件，返回删除数量。
  Future<int> clearCachedDownloads();

  /// 取消当前正在进行的检查或下载请求。
  void cancelActiveOperation();

  void dispose();
}

/// 基于 GitHub Releases API 的更新服务（Android 优先）。
class GithubAppUpdateService implements AppUpdateService {
  GithubAppUpdateService({
    this.owner = '',
    this.repo = '',
    http.Client? client,
    Future<Directory> Function()? cacheDirectory,
    this.proxyPort,
    this.checkTimeout = const Duration(seconds: 20),
    this.downloadTimeout = const Duration(minutes: 10),
  }) : _client = client ?? http.Client(),
       _cacheDirectory = cacheDirectory;

  static String get _userAgent =>
      Platform.isWindows ? 'Nier-Windows-Client' : 'Nier-Android-Client';

  /// GitHub 仓库 owner，默认留空，由调用方（main/providers）注入。
  final String owner;

  /// GitHub 仓库名，默认留空。
  final String repo;

  /// 检查更新的网络超时。
  final Duration checkTimeout;

  /// 下载 APK 的网络超时。
  final Duration downloadTimeout;

  final http.Client _client;
  final Future<Directory> Function()? _cacheDirectory;

  /// 返回当前运行中的本地代理端口（<= 0 表示未运行）。
  final Future<int> Function()? proxyPort;

  String? _atomEtag;
  UpdateRelease? _cachedRelease;
  http.Client? _activeClient;
  bool _cancelled = false;

  @override
  void cancelActiveOperation() {
    _cancelled = true;
    _activeClient?.close();
    _activeClient = null;
  }

  Future<int> _activeProxyPort() async {
    try {
      final port = await proxyPort?.call() ?? 0;
      return port > 0 ? port : 0;
    } catch (_) {
      return 0;
    }
  }

  /// 若 Nier 代理正在运行，优先经由本地 mixed-port 发起请求（让 mihomo 按规则分流），
  /// 失败时自动回退直连。
  Future<({http.StreamedResponse response, http.Client? ownedClient})>
  _sendPreferProxy(http.Request Function() buildRequest, Duration timeout) async {
    _cancelled = false;
    final port = await _activeProxyPort();
    if (port > 0) {
      IOClient? proxied;
      try {
        final raw = HttpClient()
          ..connectionTimeout = const Duration(seconds: 12)
          ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
        proxied = IOClient(raw);
        _activeClient = proxied;
        final res = await proxied.send(buildRequest()).timeout(timeout);
        if (_cancelled) {
          await res.stream.drain<void>();
          proxied.close();
          throw const AppUpdateException(
            AppUpdateErrorType.downloadFailed,
            details: '已取消',
          );
        }
        if (res.statusCode < 500) {
          return (response: res, ownedClient: proxied);
        }
        await res.stream.drain<void>();
        proxied.close();
        _activeClient = null;
      } catch (error) {
        proxied?.close();
        _activeClient = null;
        if (_cancelled) {
          throw const AppUpdateException(
            AppUpdateErrorType.downloadFailed,
            details: '已取消',
          );
        }
        debugPrint('[AppUpdate] 本地代理请求失败，回退直连: $error');
      }
    }
    if (_cancelled) {
      throw const AppUpdateException(
        AppUpdateErrorType.downloadFailed,
        details: '已取消',
      );
    }
    final res = await _client.send(buildRequest()).timeout(timeout);
    return (response: res, ownedClient: null);
  }

  @override
  bool get isConfigured => owner.trim().isNotEmpty && repo.trim().isNotEmpty;

  @override
  Future<UpdateRelease?> checkForUpdate({
    required String currentVersion,
  }) async {
    if (!isConfigured) {
      throw const AppUpdateException(AppUpdateErrorType.notConfigured);
    }

    // 1. 优先读取 Releases Atom Feed（不经过 api.github.com，不受 60 次/小时限制）。
    AppUpdateException? atomError;
    try {
      final release = await _checkAtom();
      if (release != null) {
        debugPrint(
          '[AppUpdate] Atom 最新版本 ${release.version}，当前 $currentVersion',
        );
        return isNewerVersion(release.version, currentVersion)
            ? release
            : null;
      }
    } on AppUpdateException catch (error) {
      atomError = error;
      debugPrint('[AppUpdate] Atom 检查失败: ${error.message}');
    }

    // 2. 兜底：解析 releases/latest 的 302 跳转得到 tag。
    try {
      final release = await _checkLatestRedirect();
      if (release != null) {
        debugPrint(
          '[AppUpdate] HTML 兜底最新版本 ${release.version}，当前 $currentVersion',
        );
        return isNewerVersion(release.version, currentVersion)
            ? release
            : null;
      }
    } on AppUpdateException catch (error) {
      debugPrint('[AppUpdate] HTML 兜底失败: ${error.message}');
    }

    // 3. 网络失败时回退到上一次成功解析到的缓存版本。
    final cached = _cachedRelease;
    if (cached != null && isNewerVersion(cached.version, currentVersion)) {
      return cached;
    }
    if (atomError != null) throw atomError;
    return null;
  }

  Future<UpdateRelease?> _checkAtom() async {
    final uri = Uri.parse(
      'https://github.com/${owner.trim()}/${repo.trim()}/releases.atom',
    );
    http.Request buildRequest() {
      final req = http.Request('GET', uri);
      req.headers.addAll({
        'Accept': 'application/atom+xml, application/xml;q=0.9, */*;q=0.8',
        'User-Agent': _userAgent,
        'If-None-Match': ?_atomEtag,
      });
      return req;
    }

    late final http.Response response;
    http.Client? ownedClient;
    try {
      final sent = await _sendPreferProxy(buildRequest, checkTimeout);
      ownedClient = sent.ownedClient;
      response = await http.Response.fromStream(sent.response);
    } on TimeoutException {
      throw const AppUpdateException(
        AppUpdateErrorType.networkUnavailable,
        details: '请求超时',
      );
    } on SocketException catch (error) {
      throw AppUpdateException(
        AppUpdateErrorType.networkUnavailable,
        details: error.message,
      );
    } on http.ClientException catch (error) {
      throw AppUpdateException(
        AppUpdateErrorType.networkUnavailable,
        details: error.message,
      );
    } finally {
      ownedClient?.close();
    }

    if (response.statusCode == 304) {
      return _cachedRelease;
    }
    if (response.statusCode == 404) {
      throw const AppUpdateException(
        AppUpdateErrorType.noPublishedRelease,
        statusCode: 404,
      );
    }
    if (response.statusCode != 200) {
      throw AppUpdateException(
        AppUpdateErrorType.serviceUnavailable,
        statusCode: response.statusCode,
        details: 'HTTP ${response.statusCode}',
      );
    }

    _atomEtag = response.headers['etag'];
    final release = AtomReleaseParser.parse(
      utf8.decode(response.bodyBytes, allowMalformed: true),
      owner: owner.trim(),
      repo: repo.trim(),
    );
    if (release != null) {
      _cachedRelease = release;
    }
    return release;
  }

  Future<UpdateRelease?> _checkLatestRedirect() async {
    final uri = Uri.parse(
      'https://github.com/${owner.trim()}/${repo.trim()}/releases/latest',
    );
    http.Request buildRequest() => http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'text/html,application/xhtml+xml',
        'User-Agent': _userAgent,
      });

    late final http.Response response;
    http.Client? ownedClient;
    try {
      final sent = await _sendPreferProxy(buildRequest, checkTimeout);
      ownedClient = sent.ownedClient;
      response = await http.Response.fromStream(sent.response);
    } on TimeoutException {
      throw const AppUpdateException(
        AppUpdateErrorType.networkUnavailable,
        details: '请求超时',
      );
    } on SocketException catch (error) {
      throw AppUpdateException(
        AppUpdateErrorType.networkUnavailable,
        details: error.message,
      );
    } on http.ClientException catch (error) {
      throw AppUpdateException(
        AppUpdateErrorType.networkUnavailable,
        details: error.message,
      );
    } finally {
      ownedClient?.close();
    }

    final location = response.headers['location'] ?? '';
    final tag = AtomReleaseParser.tagFromHtml(location) ??
        AtomReleaseParser.tagFromHtml(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
    if (tag == null || tag.isEmpty) return null;

    final release = AtomReleaseParser.synthesizeRelease(
      owner: owner.trim(),
      repo: repo.trim(),
      tag: tag,
    );
    _cachedRelease = release;
    return release;
  }
  @override
  Future<UpdateInstallResult> downloadUpdate(
    UpdateRelease release, {
    void Function(UpdateDownloadProgress progress)? onProgress,
  }) async {
    if (!isConfigured) {
      throw const AppUpdateException(AppUpdateErrorType.notConfigured);
    }
    final isWindows = Platform.isWindows;
    final asset =
        isWindows ? release.windowsSetupAsset : release.androidApkAsset;
    if (asset == null) {
      throw AppUpdateException(
        isWindows
            ? AppUpdateErrorType.missingWindowsAsset
            : AppUpdateErrorType.missingAndroidAsset,
        details: isWindows
            ? '未找到 windows-x64-setup.exe 安装包资产'
            : '未找到 arm64 / universal 的 .apk 资产',
      );
    }

    late final Directory directory;
    try {
      directory = await _updatesDirectory();
      await directory.create(recursive: true);
    } catch (error) {
      debugPrint('[AppUpdate] 无法访问缓存目录: $error');
      throw const AppUpdateException(
        AppUpdateErrorType.downloadFailed,
        details: '无法访问应用缓存目录',
      );
    }
    final versionToken = RegExp(r'^[0-9A-Za-z.+_-]+$').hasMatch(release.version)
        ? release.version
        : 'latest';
    final fileName = 'nier-v$versionToken-${_sanitizeFileName(asset.name)}';
    final apkFile = File(p.join(directory.path, fileName));
    final partFile = File('${apkFile.path}.part');

    // 缓存命中：文件大小与 Release 资产一致时直接复用，避免重复下载。
    if (await _isCompleteFile(apkFile, asset)) {
      debugPrint('[AppUpdate] 复用已下载的 APK: ${apkFile.path}');
      final cachedBytes = await apkFile.length();
      onProgress?.call(
        UpdateDownloadProgress(
          receivedBytes: cachedBytes,
          totalBytes: cachedBytes,
        ),
      );
      return UpdateInstallResult(
        status: UpdateInstallStatus.reusedDownload,
        filePath: apkFile.path,
        message: '已复用缓存中的安装包',
      );
    }

    http.Request buildRequest() {
      final req = http.Request('GET', Uri.parse(asset.browserDownloadUrl));
      req.headers.addAll({
        'Accept': 'application/octet-stream',
        'User-Agent': _userAgent,
      });
      return req;
    }

    RandomAccessFile? output;
    http.Client? ownedClient;
    try {
      final sent = await _sendPreferProxy(buildRequest, downloadTimeout);
      ownedClient = sent.ownedClient;
      final response = sent.response;
      if (response.statusCode != 200) {
        await response.stream.listen((_) {}).cancel();
        throw AppUpdateException(
          AppUpdateErrorType.downloadFailed,
          statusCode: response.statusCode,
          details: 'HTTP ${response.statusCode}',
        );
      }

      final declaredBytes = response.contentLength;
      final totalBytes = (declaredBytes != null && declaredBytes > 0)
          ? declaredBytes
          : (asset.size > 0 ? asset.size : null);
      debugPrint(
        '[AppUpdate] 开始下载 ${asset.name}，content-length=$declaredBytes，'
        '资产大小=${asset.size}',
      );

      output = await partFile.open(mode: FileMode.write);
      var receivedBytes = 0;
      final stopwatch = Stopwatch()..start();
      await for (final chunk in response.stream.timeout(downloadTimeout)) {
        if (_cancelled) {
          throw const AppUpdateException(
            AppUpdateErrorType.downloadFailed,
            details: '已取消',
          );
        }
        await output.writeFrom(chunk);
        receivedBytes += chunk.length;
        if (totalBytes != null && receivedBytes > totalBytes) {
          throw const AppUpdateException(
            AppUpdateErrorType.integrityMismatch,
            details: '下载数据超过声明大小',
          );
        }
        final elapsedMs = stopwatch.elapsedMilliseconds;
        final speed = elapsedMs <= 0 ? 0.0 : receivedBytes * 1000 / elapsedMs;
        onProgress?.call(
          UpdateDownloadProgress(
            receivedBytes: receivedBytes,
            totalBytes: totalBytes,
            speedBytesPerSecond: speed.toDouble(),
          ),
        );
      }
      await output.flush();
      await output.close();
      output = null;

      // 完整性校验：优先比对 HTTP content-length，其次比对 Release 资产大小。
      final actualBytes = await partFile.length();
      if (totalBytes != null && actualBytes != totalBytes) {
        throw AppUpdateException(
          AppUpdateErrorType.integrityMismatch,
          details: '已下载 $actualBytes 字节，预期 $totalBytes 字节',
        );
      }
      if (asset.size > 0 && actualBytes != asset.size) {
        debugPrint(
          '[AppUpdate] 文件大小与 GitHub 资产大小不一致: '
          'actual=$actualBytes, asset=${asset.size}',
        );
      }
      // 校验 GitHub Release 附带的 .sha256 文件，防止安装包被篡改或损坏。
      final expectedSha = await _fetchExpectedSha256(
        '${asset.browserDownloadUrl}.sha256',
      );
      if (expectedSha != null) {
        final actualSha =
            (await sha256.bind(partFile.openRead()).first).toString().toLowerCase();
        if (actualSha != expectedSha) {
          throw AppUpdateException(
            AppUpdateErrorType.integrityMismatch,
            details: 'SHA-256 校验失败（预期 ${expectedSha.substring(0, 8)}…，实际 ${actualSha.substring(0, 8)}…）',
          );
        }
        debugPrint('[AppUpdate] SHA-256 校验通过: $actualSha');
      }

      if (await apkFile.exists()) {
        await apkFile.delete();
      }
      final savedFile = await partFile.rename(apkFile.path);
      debugPrint('[AppUpdate] 下载完成: ${savedFile.path}（$actualBytes 字节）');
      return UpdateInstallResult(
        status: UpdateInstallStatus.downloaded,
        filePath: savedFile.path,
        message: '下载完成，可打开 Release 页面手动安装',
      );
    } on TimeoutException {
      debugPrint('[AppUpdate] 下载超时: ${asset.browserDownloadUrl}');
      throw const AppUpdateException(
        AppUpdateErrorType.downloadFailed,
        details: '下载超时',
      );
    } on AppUpdateException {
      rethrow;
    } on FileSystemException catch (error) {
      debugPrint('[AppUpdate] 写入缓存失败: ${error.message}');
      throw AppUpdateException(
        AppUpdateErrorType.downloadFailed,
        details: '写入缓存目录失败',
      );
    } catch (error) {
      debugPrint('[AppUpdate] 下载异常: $error');
      throw AppUpdateException(
        AppUpdateErrorType.downloadFailed,
        details: error.toString(),
      );
    } finally {
      if (identical(_activeClient, ownedClient)) {
        _activeClient = null;
      }
      ownedClient?.close();
      try {
        await output?.close();
      } catch (error) {
        debugPrint('[AppUpdate] 关闭临时文件失败: $error');
      }
      try {
        if (await partFile.exists()) {
          await partFile.delete();
        }
      } catch (error) {
        debugPrint('[AppUpdate] 清理临时文件失败: $error');
      }
    }
  }

  @override
  Future<void> openReleasePage(UpdateRelease release) async {
    var url = release.htmlUrl.trim();
    if (url.isEmpty) {
      if (!isConfigured) {
        throw const AppUpdateException(AppUpdateErrorType.notConfigured);
      }
      url = 'https://github.com/${owner.trim()}/${repo.trim()}/releases/latest';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw const AppUpdateException(
        AppUpdateErrorType.openReleasePageFailed,
        details: 'Release 地址无效',
      );
    }
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw const AppUpdateException(
          AppUpdateErrorType.openReleasePageFailed,
          details: '没有可打开该链接的应用',
        );
      }
      debugPrint('[AppUpdate] 已打开 Release 页面: $url');
    } on AppUpdateException {
      rethrow;
    } catch (error) {
      debugPrint('[AppUpdate] 打开 Release 页面失败: $error');
      throw AppUpdateException(
        AppUpdateErrorType.openReleasePageFailed,
        details: error.toString(),
      );
    }
  }

  @override
  Future<int> clearCachedDownloads() async {
    final directory = await _updatesDirectory();
    if (!await directory.exists()) {
      return 0;
    }
    var removed = 0;
    await for (final entity in directory.list()) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (!name.endsWith('.apk') &&
          !name.endsWith('.exe') &&
          !name.endsWith('.part')) {
        continue;
      }
      try {
        await entity.delete();
        removed++;
      } catch (error) {
        debugPrint('[AppUpdate] 删除缓存失败 ${entity.path}: $error');
      }
    }
    debugPrint('[AppUpdate] 已清理 $removed 个缓存文件');
    return removed;
  }

  @override
  void dispose() {
    _client.close();
  }

  Future<Directory> _updatesDirectory() async {
    if (_cacheDirectory != null) {
      return _cacheDirectory();
    }
    final cache = Platform.isWindows
        ? await appSupportDirectory()
        : await getTemporaryDirectory();
    return Directory(p.join(cache.path, 'updates'));
  }

  Future<String?> _fetchExpectedSha256(String shaUrl) async {
    http.Client? ownedClient;
    try {
      http.Request buildRequest() => http.Request('GET', Uri.parse(shaUrl))
        ..headers['User-Agent'] = _userAgent;
      final sent = await _sendPreferProxy(
        buildRequest,
        const Duration(seconds: 10),
      );
      ownedClient = sent.ownedClient;
      final streamed = sent.response;
      if (streamed.statusCode != 200) {
        await streamed.stream.drain<void>();
        return null;
      }
      final body = await http.Response.fromStream(streamed);
      final match = RegExp(r'([0-9a-fA-F]{64})').firstMatch(body.body);
      return match?.group(1)?.toLowerCase();
    } catch (error) {
      debugPrint('[AppUpdate] 未获取到 .sha256 校验文件，跳过哈希校验: $error');
      return null;
    } finally {
      ownedClient?.close();
    }
  }

  Future<bool> _isCompleteFile(File file, UpdateAsset asset) async {
    try {
      if (!await file.exists()) {
        return false;
      }
      final length = await file.length();
      if (length <= 0) {
        return false;
      }
      return asset.size <= 0 || length == asset.size;
    } on FileSystemException {
      return false;
    }
  }

  static String _sanitizeFileName(String name) {
    final sanitized = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return sanitized.isEmpty ? 'update.apk' : sanitized;
  }
}

/// 版本号解析：支持常规 3 段（如 `0.2.4`）与版本内修复 4 段（如 `0.2.4.1`），缺省段按 `0` 处理。
List<int> parseVersionNumbers(String value) {
  final normalized = value.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final core = normalized.split('-').first.split('+').first;
  final parts = core.split('.');
  return [
    for (var index = 0; index < 4; index++)
      if (index < parts.length) int.tryParse(parts[index]) ?? 0 else 0,
  ];
}

/// 版本号比较：返回负数表示 left < right（`0.2.4` < `0.2.4.1` < `0.2.4.2` < `0.2.5`）。
int compareVersions(String left, String right) {
  final leftParts = parseVersionNumbers(left);
  final rightParts = parseVersionNumbers(right);
  for (var index = 0; index < 4; index++) {
    final delta = leftParts[index].compareTo(rightParts[index]);
    if (delta != 0) {
      return delta;
    }
  }
  return 0;
}

bool isNewerVersion(String candidate, String current) =>
    compareVersions(candidate, current) > 0;

/// 人类可读的字节大小。
String formatBytes(int bytes) {
  const units = <String>['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 人类可读的下载速度。
String formatSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) {
    return '—';
  }
  return '${formatBytes(bytesPerSecond.round())}/s';
}

/// 默认更新服务：owner/repo 留空，主代理通过 override 或修改默认值注入。
final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final service = GithubAppUpdateService(
    owner: 'MT-Y-TM',
    repo: 'Nier',
    proxyPort: () => ref.read(bridgeProvider).proxyPort(),
  );
  ref.onDispose(service.dispose);
  return service;
});
