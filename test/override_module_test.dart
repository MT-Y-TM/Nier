import 'package:flutter_test/flutter_test.dart';
import 'package:nier/models/override_module.dart';
import 'package:nier/services/config_composer.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('OverrideModule', () {
    test('JSON round-trip', () {
      final module = OverrideModule(
        id: '1',
        name: '测试覆写',
        enabled: false,
        global: true,
        content: 'rules:\n  append:\n    - MATCH,DIRECT\n',
        updatedAt: DateTime(2026, 11, 28),
      );
      final decoded = OverrideModule.fromJson(module.toJson());
      expect(decoded.id, '1');
      expect(decoded.name, '测试覆写');
      expect(decoded.enabled, isFalse);
      expect(decoded.global, isTrue);
      expect(decoded.content, contains('MATCH,DIRECT'));
    });

    test('列表序列化与解析', () {
      final modules = [
        OverrideModule(id: 'a', name: 'A', content: '', updatedAt: DateTime(2026)),
        OverrideModule(id: 'b', name: 'B', content: '', updatedAt: DateTime(2026)),
      ];
      final list = OverrideModule.listFromJson(OverrideModule.listToJson(modules));
      expect(list.map((m) => m.id), ['a', 'b']);
    });
  });

  group('多模块顺序合并', () {
    Map<String, dynamic> base() => toPlainMap(loadYaml('''
mode: rule
dns:
  enable: true
  nameserver: [223.5.5.5]
rules:
  - MATCH,DIRECT
''') as Map);

    test('模块按顺序叠加，后者可覆盖前者', () {
      var working = base();
      working = ConfigComposer.compose(
        working,
        OverrideConfig.fromYaml('''
rules:
  prepend:
    - "DOMAIN-SUFFIX,a.com,DIRECT"
general:
  log-level: info
'''),
      );
      working = ConfigComposer.compose(
        working,
        OverrideConfig.fromYaml('''
general:
  log-level: debug
rules:
  prepend:
    - "DOMAIN-SUFFIX,b.com,DIRECT"
'''),
      );
      expect(working['log-level'], 'debug');
      expect(working['rules'], [
        'DOMAIN-SUFFIX,b.com,DIRECT',
        'DOMAIN-SUFFIX,a.com,DIRECT',
        'MATCH,DIRECT',
      ]);
    });
  });
}
