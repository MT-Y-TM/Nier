import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/kernel_settings.dart';

void main() {
  test('内核端口设置写入运行配置', () async {
    final dir = await Directory.systemTemp.createTemp('nier-kernel-test-');
    final file = File('${dir.path}/config.yaml');
    await file.writeAsString('mixed-port: 1\nproxies: []\n');
    const settings = KernelSettings(
      mixedPort: 17890,
      socksPort: 17891,
      httpPort: 17892,
      controllerHost: '127.0.0.1',
      controllerPort: 17893,
      ipv6: true,
    );
    await settings.applyToRuntimeFile(file.path);
    final text = await file.readAsString();
    expect(text, contains('mixed-port: 17890'));
    expect(text, contains('socks-port: 17891'));
    expect(text, contains('port: 17892'));
    expect(text, contains('external-controller:'));
    expect(text, contains('127.0.0.1:17893'));
    expect(text, contains('ipv6: true'));
    await dir.delete(recursive: true);
  });
}
