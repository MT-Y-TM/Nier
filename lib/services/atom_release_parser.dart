import '../models/update_release.dart';

/// 解析 GitHub Releases Atom Feed，并生成不含 API 依赖的版本信息。
///
/// Atom 请求走 `github.com/<owner>/<repo>/releases.atom`，不经过
/// `api.github.com`，因此不会触发未登录 API 的 60 次/小时限制。
class AtomReleaseParser {
  AtomReleaseParser._();

  static final RegExp _entryPattern = RegExp(
    r'<entry\b[\s\S]*?</entry>',
    caseSensitive: false,
  );
  static final RegExp _linkPattern = RegExp(
    r'<link\b[^>]*href="([^"]+)"[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _contentPattern = RegExp(
    r'<content\b[^>]*>([\s\S]*?)</content>',
    caseSensitive: false,
  );
  static final RegExp _updatedPattern = RegExp(
    r'<updated>([^<]+)</updated>',
    caseSensitive: false,
  );
  static final RegExp _tagPattern = RegExp(r'/releases/tag/([^/?#"]+)');

  /// 解析 Feed 中最新的一条 Release；Feed 为空或格式异常时返回 null。
  static UpdateRelease? parse(
    String xml, {
    required String owner,
    required String repo,
  }) {
    final entry = _entryPattern.firstMatch(xml)?.group(0);
    if (entry == null || entry.isEmpty) return null;

    String? tag;
    for (final match in _linkPattern.allMatches(entry)) {
      final href = _decodeXml(match.group(1) ?? '');
      final tagMatch = _tagPattern.firstMatch(href);
      if (tagMatch != null) {
        tag = Uri.decodeComponent(tagMatch.group(1)!);
        break;
      }
    }
    if (tag == null || tag.isEmpty) return null;

    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    if (version.isEmpty) return null;

    final rawContent = _contentPattern.firstMatch(entry)?.group(1) ?? '';
    final body = _htmlToPlainText(rawContent);
    final updated = _updatedPattern.firstMatch(entry)?.group(1);
    final publishedAt =
        DateTime.tryParse(updated ?? '')?.toUtc() ?? DateTime.now().toUtc();

    return synthesizeRelease(
      owner: owner,
      repo: repo,
      tag: tag,
      body: body,
      publishedAtUtc: publishedAt,
    );
  }

  /// 由 tag 推导固定命名的 APK / Windows 安装包资产。
  ///
  /// 发布工作流始终生成 `nier-<version>-arm64.apk` 与
  /// `nier-<version>-windows-x64-setup.exe`，因此无需调用 API
  /// 也能得到稳定的下载地址。
  static UpdateRelease synthesizeRelease({
    required String owner,
    required String repo,
    required String tag,
    String body = '',
    DateTime? publishedAtUtc,
  }) {
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final encodedTag = Uri.encodeComponent(tag);
    final apkName = 'nier-$version-arm64.apk';
    final winSetupName = 'nier-$version-windows-x64-setup.exe';
    return UpdateRelease(
      tagName: tag,
      version: version,
      publishedAtUtc: publishedAtUtc ?? DateTime.now().toUtc(),
      body: body,
      htmlUrl: 'https://github.com/$owner/$repo/releases/tag/$encodedTag',
      assets: [
        UpdateAsset(
          name: apkName,
          browserDownloadUrl:
              'https://github.com/$owner/$repo/releases/download/$encodedTag/$apkName',
        ),
        UpdateAsset(
          name: winSetupName,
          browserDownloadUrl:
              'https://github.com/$owner/$repo/releases/download/$encodedTag/$winSetupName',
        ),
      ],
    );
  }

  /// 从 HTML 页面/重定向地址中提取 tag，用于 Atom 失败时的兜底。
  static String? tagFromHtml(String htmlOrUrl) {
    final match = RegExp(
      r'/releases/tag/([^/?#"\s]+)',
      caseSensitive: false,
    ).firstMatch(htmlOrUrl);
    if (match == null) return null;
    final tag = Uri.decodeComponent(match.group(1)!);
    return tag.isEmpty ? null : tag;
  }

  static String _decodeXml(String value) {
    return value
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  static String _htmlToPlainText(String html) {
    var text = _decodeXml(html);
    text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }
}
