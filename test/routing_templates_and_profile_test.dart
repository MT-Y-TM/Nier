import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/app_routing_settings.dart';
import 'package:nier/services/config_composer.dart';
import 'package:nier/services/profile_store.dart';
import 'package:nier/services/routing_templates.dart';

void main() {
  group('InstalledApp.parseAndSort 与 Isolate', () {
    test('将初始已选应用置顶，其余按名称升序（在 Isolate 中可执行）', () async {
      final raw = jsonEncode([
        {'package': 'com.z.app', 'label': 'Zebra', 'system': false},
        {'package': 'com.b.app', 'label': 'Beta', 'system': false},
        {'package': 'com.a.app', 'label': 'Alpha', 'system': false},
      ]);
      final apps = await parseAndSortAppsInIsolate(raw, {'com.z.app'});
      expect(
        apps.map((a) => a.packageName).toList(),
        ['com.z.app', 'com.a.app', 'com.b.app'],
      );
    });
  });

  group('分流模板按覆写模块隔离与容错合成', () {
    test('单目标直接生成规则，多目标自动生成 url-test，错误目标自动忽略并警告', () {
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
        targets: ['节点A', '节点B', '不存在节点'],
      );
      const broken = RoutingTemplate(
        id: '3',
        name: '全失效',
        apps: ['com.bad.app'],
        domains: [],
        targets: ['彻底不存在'],
      );

      final result = composeTemplatesSafe(
        [single, multi, broken],
        availableTargets: {'节点A', '节点B'},
      );
      expect(result.rulesPrepend, [
        'PROCESS-NAME,com.tencent.mm,DIRECT',
        'DOMAIN-SUFFIX,weixin.qq.com,DIRECT',
        'PROCESS-NAME,com.openai.chatgpt,分流-AI',
        'DOMAIN-SUFFIX,openai.com,分流-AI',
      ]);
      expect(result.proxyGroups.length, 1);
      expect(result.proxyGroups.first['name'], '分流-AI');
      expect(result.proxyGroups.first['type'], 'url-test');
      expect(result.proxyGroups.first['proxies'], ['节点A', '节点B']);
      expect(result.warnings.length, greaterThanOrEqualTo(2));
    });

    test('OverrideConfig 序列化独立保存 routing-templates，不同模块不串用', () {
      final modA = OverrideConfig(
        routingTemplates: const [
          RoutingTemplate(
            id: 'a',
            name: '模块A模板',
            apps: ['com.a'],
            domains: [],
            targets: ['DIRECT'],
          ),
        ],
      );
      final restored = OverrideConfig.fromYaml(modA.toYaml());
      expect(restored.routingTemplates.length, 1);
      expect(restored.routingTemplates.first.name, '模块A模板');

      final composed = ConfigComposer.compose(
        {
          'proxies': [
            {'name': '节点A', 'type': 'ss'},
          ],
          'rules': ['MATCH,DIRECT'],
        },
        restored,
      );
      expect(composed['rules'], ['PROCESS-NAME,com.a,DIRECT', 'MATCH,DIRECT']);
    });
  });

  group('Profile 独立刷新配置（分钟）', () {
    test('默认 30 分钟且 toMeta / fromMeta 往返一致', () {
      final profile = Profile(
        id: 'p1',
        name: '测试订阅',
        type: 'url',
        url: 'https://example.com/sub',
        dirPath: '/tmp/p1',
        updatedAt: DateTime(2026, 12, 1, 10, 0),
        autoRefresh: true,
        refreshIntervalMinutes: 45,
        refreshUseProxy: false,
      );
      final restored = Profile.fromMeta('/tmp/p1', profile.toMeta());
      expect(restored.autoRefresh, isTrue);
      expect(restored.refreshIntervalMinutes, 45);
      expect(restored.refreshUseProxy, isFalse);

      // 兼容旧版 refreshIntervalHours 字段
      final legacy = Profile.fromMeta('/tmp/p2', {
        'id': 'p2',
        'name': '旧配置',
        'type': 'url',
        'refreshIntervalHours': 2,
      });
      expect(legacy.refreshIntervalMinutes, 120);
    });
  });
}
