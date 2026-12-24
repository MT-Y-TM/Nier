import 'package:flutter_test/flutter_test.dart';
import 'package:nier/core/models.dart';

void main() {
  test('连接搜索支持域名、IP、规则、链路和网络类型', () {
    const conn = ConnectionInfo(
      id: 'conn-1',
      host: 'api.example.com',
      destination: '1.2.3.4:443',
      source: '10.0.0.2:5555',
      chains: 'Proxy → Auto',
      rule: 'DomainSuffix',
      rulePayload: 'example.com',
      network: 'tcp',
      type: 'HTTP',
    );

    expect(conn.matchesSearch(''), isTrue);
    expect(conn.matchesSearch('  API.EXAMPLE.COM '), isTrue);
    expect(conn.matchesSearch('1.2.3.4'), isTrue);
    expect(conn.matchesSearch('domainSuffix'), isTrue);
    expect(conn.matchesSearch('Proxy'), isTrue);
    expect(conn.matchesSearch('HTTP'), isTrue);
    expect(conn.matchesSearch('tcp'), isTrue);
    expect(conn.matchesSearch('not-found'), isFalse);
  });

  test('连接搜索可匹配回退到目标地址的标题', () {
    const conn = ConnectionInfo(id: 'conn-2', destination: '8.8.8.8:53');
    expect(conn.title, '8.8.8.8:53');
    expect(conn.matchesSearch('8.8.8.8'), isTrue);
    expect(conn.matchesSearch('1.1.1.1'), isFalse);
  });
}
