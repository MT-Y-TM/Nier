import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_paths.dart';

class ExternalResource {
  const ExternalResource({
    required this.id,
    required this.fileName,
    required this.label,
    required this.description,
    required this.urls,
  });

  final String id;
  final String fileName;
  final String label;
  final String description;
  final List<String> urls;

  bool get isGeoData => const {
    'geoip.metadb',
    'GeoSite.dat',
    'GeoIP.dat',
    'country.mmdb',
    'ASN.mmdb',
  }.contains(fileName);
}

class ExternalResourceStatus {
  const ExternalResourceStatus({
    required this.resource,
    required this.hasExternal,
    required this.hasBundled,
    required this.externalSize,
    required this.externalModified,
    required this.effectiveSource,
    required this.activeUrls,
    required this.hasCustomUrls,
  });

  final ExternalResource resource;
  final bool hasExternal;
  final bool hasBundled;
  final int externalSize;
  final DateTime? externalModified;
  final String effectiveSource; // external / bundled / missing
  final List<String> activeUrls;
  final bool hasCustomUrls;
}

/// 单个外部资源下载的可取消令牌。
class ExternalResourceCancelToken {
  bool _cancelled = false;
  HttpClient? _client;

  bool get isCancelled => _cancelled;

  void attach(HttpClient client) {
    _client = client;
    if (_cancelled) {
      client.close(force: true);
    }
  }

  void detach() {
    _client = null;
  }

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
    _client = null;
  }
}

/// 外部资源下载被用户取消时抛出。
class ExternalResourceCancelledException implements Exception {
  const ExternalResourceCancelledException(this.label);

  final String label;

  @override
  String toString() => '$label 下载已取消';
}

typedef ExternalDownloadProgressCallback = void Function(
  int receivedBytes,
  int totalBytes,
);

class ExternalResourceService {
  ExternalResourceService._();

  static const String mirrorPrefix = 'https://ghfast.top/';
  static const String _customUrlsKeyPrefix = 'nier.external_resources.urls.';

  static const List<ExternalResource> resources = [
    ExternalResource(
      id: 'geoip-metadb',
      fileName: 'geoip.metadb',
      label: 'GeoIP MMDB',
      description: 'GEOIP 规则使用的 MaxMind 数据库',
      urls: [
        'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb',
        '${mirrorPrefix}https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb',
      ],
    ),
    ExternalResource(
      id: 'geosite',
      fileName: 'GeoSite.dat',
      label: 'GeoSite',
      description: 'GEOSITE / fallback-filter 使用的域名分类数据',
      urls: [
        'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat',
        '${mirrorPrefix}https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat',
        'https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geosite.dat',
      ],
    ),
    ExternalResource(
      id: 'geoip-dat',
      fileName: 'GeoIP.dat',
      label: 'GeoIP DAT',
      description: 'geodata-mode: dat 时使用的 IP 分类数据',
      urls: [
        'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat',
        '${mirrorPrefix}https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat',
        'https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.dat',
      ],
    ),
    ExternalResource(
      id: 'country-mmdb',
      fileName: 'country.mmdb',
      label: 'Country MMDB',
      description: '国家/地区 IP 数据库（仅部分配置需要）',
      urls: [
        'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country-lite.mmdb',
        '${mirrorPrefix}https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country-lite.mmdb',
      ],
    ),
    ExternalResource(
      id: 'asn-mmdb',
      fileName: 'ASN.mmdb',
      label: 'ASN MMDB',
      description: 'IP-ASN 规则使用的 ASN 数据库',
      urls: [
        'https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/GeoLite2-ASN.mmdb',
        '${mirrorPrefix}https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/GeoLite2-ASN.mmdb',
      ],
    ),
  ];

  static Future<Directory> externalDir() async {
    final base = await appSupportDirectory();
    final dir = Directory(p.join(base.path, 'resources'));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<Directory> bundledDir() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    return Directory(p.join(exeDir, 'core'));
  }

  /// 读取本地自定义的下载来源列表；未自定义时返回 null。
  static Future<List<String>?> loadCustomUrls(String resourceId) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList('$_customUrlsKeyPrefix$resourceId');
    if (stored == null) return null;
    final cleaned = stored
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// 保存本地自定义下载来源列表；传入空列表时恢复默认来源。
  static Future<void> saveCustomUrls(
    String resourceId,
    List<String> urls,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_customUrlsKeyPrefix$resourceId';
    final cleaned = urls
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (cleaned.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setStringList(key, cleaned);
    }
  }

  static Future<List<ExternalResourceStatus>> listStatuses() async {
    final external = await externalDir();
    final bundled = await bundledDir();
    final result = <ExternalResourceStatus>[];
    for (final resource in resources) {
      final externalFile = File(p.join(external.path, resource.fileName));
      final bundledFile = File(p.join(bundled.path, resource.fileName));
      final hasExternal = await externalFile.exists();
      final hasBundled = await bundledFile.exists();
      final customUrls = await loadCustomUrls(resource.id);
      result.add(
        ExternalResourceStatus(
          resource: resource,
          hasExternal: hasExternal,
          hasBundled: hasBundled,
          externalSize: hasExternal ? await externalFile.length() : 0,
          externalModified:
              hasExternal ? await externalFile.lastModified() : null,
          effectiveSource: hasExternal
              ? 'external'
              : (hasBundled ? 'bundled' : 'missing'),
          activeUrls: customUrls ?? resource.urls,
          hasCustomUrls: customUrls != null,
        ),
      );
    }
    return result;
  }

  static Future<void> update(
    ExternalResource resource, {
    List<String>? urlsOverride,
    ExternalResourceCancelToken? cancelToken,
    ExternalDownloadProgressCallback? onProgress,
  }) async {
    final dir = await externalDir();
    final target = File(p.join(dir.path, resource.fileName));
    final temp = File('${target.path}.part');
    final urls = urlsOverride ??
        await loadCustomUrls(resource.id) ??
        resource.urls;
    Object? lastError;
    for (final url in urls) {
      if (cancelToken?.isCancelled ?? false) {
        throw ExternalResourceCancelledException(resource.label);
      }
      HttpClient? client;
      try {
        client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 20);
        cancelToken?.attach(client);
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set('User-Agent', 'Nier');
        final response = await request.close();
        if (cancelToken?.isCancelled ?? false) {
          await response.drain<void>();
          throw ExternalResourceCancelledException(resource.label);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          lastError = 'HTTP ${response.statusCode}';
          await response.drain<void>();
          continue;
        }
        final totalBytes = response.contentLength > 0 ? response.contentLength : -1;
        final sink = temp.openWrite();
        var bytes = 0;
        var lastReportAt = 0;
        onProgress?.call(0, totalBytes);
        await for (final chunk in response) {
          if (cancelToken?.isCancelled ?? false) {
            await sink.close();
            throw ExternalResourceCancelledException(resource.label);
          }
          bytes += chunk.length;
          sink.add(chunk);
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - lastReportAt >= 120) {
            lastReportAt = now;
            onProgress?.call(bytes, totalBytes);
          }
        }
        await sink.flush();
        await sink.close();
        onProgress?.call(bytes, totalBytes > 0 ? totalBytes : bytes);
        if (bytes < 1024) {
          lastError = '下载内容过小（$bytes 字节）';
          continue;
        }
        await temp.rename(target.path);
        return;
      } on ExternalResourceCancelledException {
        rethrow;
      } catch (error) {
        if (cancelToken?.isCancelled ?? false) {
          throw ExternalResourceCancelledException(resource.label);
        }
        lastError = error;
      } finally {
        cancelToken?.detach();
        client?.close(force: true);
        if (await temp.exists()) {
          try {
            await temp.delete();
          } catch (_) {}
        }
      }
    }
    throw Exception('${resource.label} 更新失败：$lastError');
  }

  static Future<void> restoreBundled(ExternalResource resource) async {
    final dir = await externalDir();
    final file = File(p.join(dir.path, resource.fileName));
    if (await file.exists()) await file.delete();
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '不存在';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }
}
