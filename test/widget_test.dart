import 'package:flutter_test/flutter_test.dart';
import 'package:nier/core/models.dart';

void main() {
  group('ProxyMode', () {
    test('parse 兼容大小写与未知值', () {
      expect(ProxyMode.parse('global'), ProxyMode.global);
      expect(ProxyMode.parse('Global'), ProxyMode.global);
      expect(ProxyMode.parse('direct'), ProxyMode.direct);
      expect(ProxyMode.parse('rule'), ProxyMode.rule);
      expect(ProxyMode.parse(null), ProxyMode.rule);
      expect(ProxyMode.parse('unknown'), ProxyMode.rule);
    });
  });

  group('TrafficInfo', () {
    test('格式化流量单位', () {
      expect(TrafficInfo.formatBytes(512), '512 B');
      expect(TrafficInfo.formatBytes(1024), '1.0 KB');
      expect(TrafficInfo.formatBytes(1024 * 1024), '1.0 MB');
    });

    test('从 map 解析', () {
      final info = TrafficInfo.fromMap({
        'up': 10,
        'down': 20,
        'upTotal': 100,
        'downTotal': 200,
      });
      expect(info.up, 10);
      expect(info.down, 20);
      expect(info.upTotal, 100);
      expect(info.downTotal, 200);
    });
  });

  group('ProxyGroup', () {
    test('解析代理组 JSON', () {
      const json = '[{"name":"节点选择","type":"Selector","now":"A","proxies":[{"name":"A","type":"Shadowsocks","delay":120,"alive":true,"isGroup":false}]}]';
      final groups = ProxyGroup.parseList(json);
      expect(groups, hasLength(1));
      expect(groups.first.name, '节点选择');
      expect(groups.first.now, 'A');
      expect(groups.first.proxies.first.delay, 120);
    });

    test('非法 JSON 返回空列表', () {
      expect(ProxyGroup.parseList(null), isEmpty);
      expect(ProxyGroup.parseList(''), isEmpty);
      expect(ProxyGroup.parseList('{}'), isEmpty);
    });
  });
}
