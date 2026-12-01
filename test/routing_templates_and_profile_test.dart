import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/app_routing_settings.dart';
import 'package:nier/services/profile_store.dart';
import 'package:nier/services/routing_templates.dart';

void main() {
  group('InstalledApp.parseAndSort', () {
    test('将初始已选应用置顶，其余按名称升序', () {
      final raw = jsonEncode([
        {'package': 'com.z.app', 'label': 'Zebra', 'system': false},
        {'package': 'com.b.app', 'label': 'Beta', 'system': false},
        {'package': 'com.a.app', 'label': 'Alpha', 'system': false},
      ]);
      final apps = InstalledApp.parseAndSort(raw, {'com.z.app'});
      expect(
        apps.map((a) => a.packageName).toList(),
        ['com.z.app', 'com.a.app', 'com.b.app'],
      );
    });
  });

  group('composeTemplatesOverride', () {
    test('单目标直接生成前置规则，多目标自动生成 url-test 分组', () {
      const single = RoutingTemplate(
        id: '1',
        name: '直连',
        apps: ['com.tencent.mm'],
        domains: ['https://weixin.qq.com/path'],
        targets: ['DIRECT'],
      );
      const multi = RoutingTemplate(
        id: '2',
        name: 'AI',
        apps: ['com.openai.chatgpt'],
        domains: ['openai.com'],
        targets: ['节点A', '节点B'],
      );

      final override = composeTemplatesOverride([single, multi]);
      expect(override.rulesPrepend, [
        'PROCESS-NAME,com.tencent.mm,DIRECT',
        'DOMAIN-SUFFIX,weixin.qq.com,DIRECT',
        'PROCESS-NAME,com.openai.chatgpt,分流-AI',
        'DOMAIN-SUFFIX,openai.com,分流-AI',
      ]);
      expect(override.proxyGroups.length, 1);
      expect(override.proxyGroups.first['name'], '分流-AI');
      expect(override.proxyGroups.first['type'], 'url-test');
      expect(override.proxyGroups.first['proxies'], ['节点A', '节点B']);
    });
  });

  group('Profile 独立刷新配置', () {
    test('toMeta / fromMeta 往返一致', () {
      final profile = Profile(
        id: 'p1',
        name: '测试订阅',
        type: 'url',
        url: 'https://example.com/sub',
        dirPath: '/tmp/p1',
        updatedAt: DateTime(2026, 12, 1, 10, 0),
        autoRefresh: true,
        refreshIntervalHours: 12,
        refreshUseProxy: false,
      );
      final restored = Profile.fromMeta('/tmp/p1', profile.toMeta());
      expect(restored.autoRefresh, isTrue);
      expect(restored.refreshIntervalHours, 12);
      expect(restored.refreshUseProxy, isFalse);
    });
  });
}
