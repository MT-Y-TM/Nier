import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nier/services/app_update_service.dart';

const _atom = '''
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <updated>2026-12-01T08:00:00Z</updated>
    <link rel="alternate" href="https://github.com/MT-Y-TM/Nier/releases/tag/v0.1.7"/>
    <content type="html">&lt;p&gt;新版本说明&lt;/p&gt;</content>
  </entry>
</feed>
''';

void main() {
  test('优先使用 Atom Feed，且不请求 api.github.com', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      expect(request.url.path, '/MT-Y-TM/Nier/releases.atom');
      return http.Response.bytes(utf8.encode(_atom), 200, headers: {'etag': '"atom-1"'});
    });
    final service = GithubAppUpdateService(
      owner: 'MT-Y-TM',
      repo: 'Nier',
      client: client,
    );

    final release = await service.checkForUpdate(currentVersion: '0.1.6');
    expect(release, isNotNull);
    expect(release!.version, '0.1.7');
    expect(release.body, contains('新版本说明'));
    expect(release.androidApkAsset?.name, 'nier-0.1.7-arm64.apk');
    expect(hosts, isNotEmpty);
    expect(hosts.every((host) => host == 'github.com'), isTrue);
    service.dispose();
  });

  test('Atom 受限时回退到 releases/latest 的 302 跳转', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path.endsWith('.atom')) {
        return http.Response('rate limited', 429);
      }
      return http.Response(
        '',
        302,
        headers: {
          'location': 'https://github.com/MT-Y-TM/Nier/releases/tag/v0.1.7',
        },
      );
    });
    final service = GithubAppUpdateService(
      owner: 'MT-Y-TM',
      repo: 'Nier',
      client: client,
    );

    final release = await service.checkForUpdate(currentVersion: '0.1.6');
    expect(release, isNotNull);
    expect(release!.version, '0.1.7');
    expect(release.androidApkAsset?.browserDownloadUrl, contains('/v0.1.7/'));
    expect(paths.any((path) => path.endsWith('/releases/latest')), isTrue);
    service.dispose();
  });
}
