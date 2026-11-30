import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/atom_release_parser.dart';

void main() {
  const feed = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Release notes from Nier</title>
  <entry>
    <id>tag:github.com,2008:Repository/123/v0.1.7</id>
    <updated>2026-12-01T08:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/MT-Y-TM/Nier/releases/tag/v0.1.7"/>
    <title>Nier v0.1.7</title>
    <content type="html">&lt;h2&gt;本次更新&lt;/h2&gt;&lt;p&gt;新增应用分流&lt;br/&gt;修复更新检查&lt;/p&gt;</content>
  </entry>
  <entry>
    <updated>2026-11-30T08:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/MT-Y-TM/Nier/releases/tag/v0.1.6"/>
    <title>Nier v0.1.6</title>
    <content type="html">旧版本</content>
  </entry>
</feed>
''';

  test('解析 Atom 中最新的 Release 与 APK 下载地址', () {
    final release = AtomReleaseParser.parse(
      feed,
      owner: 'MT-Y-TM',
      repo: 'Nier',
    );
    expect(release, isNotNull);
    expect(release!.tagName, 'v0.1.7');
    expect(release.version, '0.1.7');
    expect(release.body, contains('新增应用分流'));
    expect(release.body, contains('修复更新检查'));
    expect(release.androidApkAsset?.name, 'nier-0.1.7-arm64.apk');
    expect(
      release.androidApkAsset?.browserDownloadUrl,
      'https://github.com/MT-Y-TM/Nier/releases/download/v0.1.7/nier-0.1.7-arm64.apk',
    );
  });

  test('空 Feed 与异常内容返回 null', () {
    expect(
      AtomReleaseParser.parse('<feed></feed>', owner: 'a', repo: 'b'),
      isNull,
    );
    expect(
      AtomReleaseParser.parse('not xml', owner: 'a', repo: 'b'),
      isNull,
    );
  });

  test('从 releases/tag 链接中提取 tag', () {
    expect(
      AtomReleaseParser.tagFromHtml(
        'https://github.com/MT-Y-TM/Nier/releases/tag/v0.1.7',
      ),
      'v0.1.7',
    );
    expect(AtomReleaseParser.tagFromHtml('https://github.com/MT-Y-TM/Nier'), isNull);
  });
}
