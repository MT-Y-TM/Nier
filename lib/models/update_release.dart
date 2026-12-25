/// 更新日志在状态模型中保留的最大字符数。
const int maxReleaseNotesLength = 600;

/// 把任意文本截断到 [maxLength] 个字符以内（超出时追加省略号）。
String truncateReleaseNotes(
  String text, {
  int maxLength = maxReleaseNotesLength,
}) {
  final value = text.trim();
  if (value.length <= maxLength) {
    return value;
  }
  return '${value.substring(0, maxLength).trimRight()}…';
}

/// GitHub Release 中的单个可下载资产。
class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.browserDownloadUrl,
    this.contentType = '',
    this.size = 0,
    this.id,
  });

  final String name;
  final String browserDownloadUrl;
  final String contentType;
  final int size;
  final int? id;

  bool get isApk => name.toLowerCase().endsWith('.apk');

  bool get isWindowsInstaller => name.toLowerCase().endsWith('.exe');

  bool get isWindowsSetup {
    final lower = name.toLowerCase();
    return lower.endsWith('-setup.exe') || lower.endsWith('_setup.exe');
  }

  bool get isArm64 {
    final lower = name.toLowerCase();
    return lower.contains('arm64') || lower.contains('aarch64');
  }

  bool get isUniversal => name.toLowerCase().contains('universal');

  /// Android 资产优先级：数字越小越优先。
  ///
  /// arm64 -> universal -> 其它 APK -> armeabi/armv7 -> x86 模拟器包。
  int get androidPriority {
    final lower = name.toLowerCase();
    if (lower.contains('x86') || lower.contains('x86_64')) {
      return 4;
    }
    if (lower.contains('arm64') || lower.contains('aarch64')) {
      return 0;
    }
    if (lower.contains('universal')) {
      return 1;
    }
    if (lower.contains('armeabi') || lower.contains('armv7')) {
      return 3;
    }
    return 2;
  }

  factory UpdateAsset.fromJson(Map<String, dynamic> json) {
    return UpdateAsset(
      name: json['name'] as String? ?? '',
      browserDownloadUrl: json['browser_download_url'] as String? ?? '',
      contentType: json['content_type'] as String? ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
      id: (json['id'] as num?)?.toInt(),
    );
  }

  @override
  String toString() => 'UpdateAsset($name, $size bytes)';
}

/// GitHub `releases/latest` 接口返回的版本信息。
class UpdateRelease {
  const UpdateRelease({
    required this.tagName,
    required this.version,
    required this.publishedAtUtc,
    required this.body,
    required this.htmlUrl,
    required this.assets,
  });

  final String tagName;
  final String version;
  final DateTime publishedAtUtc;
  final String body;
  final String htmlUrl;
  final List<UpdateAsset> assets;

  /// 供 UI 展示的更新日志：去掉 Markdown 图片/链接/标题标记并截断。
  String get notesSummary {
    final text = body
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
        .replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\([^)]*\)'),
          (match) => match[1]!,
        )
        .replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '')
        .replaceAll('`', '')
        .trim();
    return truncateReleaseNotes(text);
  }

  /// 挑选最适合当前设备的 Android APK 资产。
  ///
  /// 优先含 `arm64` 或 `universal` 的 `.apk`，其次其它 APK；
  /// x86 模拟器包排在最后，避免误装。
  UpdateAsset? get androidApkAsset {
    UpdateAsset? best;
    var bestPriority = 1 << 30;
    for (final asset in assets) {
      if (!asset.isApk || asset.browserDownloadUrl.isEmpty) {
        continue;
      }
      final priority = asset.androidPriority;
      if (priority < bestPriority) {
        best = asset;
        bestPriority = priority;
      }
    }
    return best;
  }

  bool get hasAndroidApk => androidApkAsset != null;

  /// 挑选最适合当前设备的 Windows 安装包资产。
  ///
  /// 优先 `*-windows-x64-setup.exe`，其次任意 `*-setup.exe`，最后任意 `.exe`。
  UpdateAsset? get windowsSetupAsset {
    UpdateAsset? best;
    var bestScore = 1 << 30;
    for (final asset in assets) {
      if (!asset.isWindowsInstaller || asset.browserDownloadUrl.isEmpty) {
        continue;
      }
      final lower = asset.name.toLowerCase();
      final score = lower.contains('windows-x64-setup.exe')
          ? 0
          : asset.isWindowsSetup
          ? 1
          : 2;
      if (score < bestScore) {
        best = asset;
        bestScore = score;
      }
    }
    return best;
  }

  bool get hasWindowsSetup => windowsSetupAsset != null;

  factory UpdateRelease.fromJson(Map<String, dynamic> json) {
    final tagName = json['tag_name'] as String? ?? '';
    return UpdateRelease(
      tagName: tagName,
      version: tagName.replaceFirst(RegExp(r'^[vV]'), ''),
      publishedAtUtc:
          DateTime.tryParse(json['published_at'] as String? ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      body: (json['body'] as String? ?? '').trim(),
      htmlUrl: json['html_url'] as String? ?? '',
      assets: ((json['assets'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(UpdateAsset.fromJson)
          .toList(growable: false),
    );
  }

  @override
  String toString() => 'UpdateRelease($version, ${assets.length} assets)';
}
