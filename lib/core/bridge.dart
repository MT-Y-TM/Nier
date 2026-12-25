import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'models.dart';

/// Flutter 与 Android 原生层（NierPlugin）之间的桥接。
class NierBridge {
  static const MethodChannel _method = MethodChannel('nier/core');
  static const EventChannel _events = EventChannel('nier/events');

  Stream<Map<String, dynamic>> events() {
    return _events.receiveBroadcastStream().where((event) => event is Map).map(
          (event) => Map<String, dynamic>.from(event as Map),
        );
  }

  Future<CoreStatus> status() async {
    final raw = await _method.invokeMethod<Map<dynamic, dynamic>>('status');
    return CoreStatus.fromMap(Map<String, dynamic>.from(raw ?? const {}));
  }

  Future<String> coreVersion() async {
    return await _method.invokeMethod<String>('coreVersion') ?? '';
  }

  /// 当前本地代理端口；未连接时返回 0。
  Future<int> proxyPort() async {
    return await _method.invokeMethod<int>('proxyPort') ?? 0;
  }

  /// 请求 VPN 授权；返回 true 表示已获得授权。
  Future<bool> prepareVpn() async {
    return await _method.invokeMethod<bool>('prepareVpn') ?? false;
  }

  /// 启动 VPN。
  ///
  /// 返回 {ok: bool, needPermission: bool?, error: String?}
  Future<Map<String, dynamic>> startVpn({
    required String configPath,
    String stack = 'mixed',
    bool ipv6 = false,
    String routingMode = 'off',
    List<String> routingPackages = const [],
  }) async {
    final raw = await _method.invokeMethod<Map<dynamic, dynamic>>('startVpn', {
      'configPath': configPath,
      'stack': stack,
      'ipv6': ipv6,
      'routingMode': routingMode,
      'routingPackages': routingPackages,
    });
    return Map<String, dynamic>.from(raw ?? const {});
  }

  /// 列出已安装应用（用于应用分流）。
  Future<String> listInstalledApps() async {
    return await _method.invokeMethod<String>('listInstalledApps') ?? '';
  }

  /// 按需读取应用图标，避免一次性把全部图标读入内存。
  Future<Uint8List?> appIcon(String packageName) async {
    return _method.invokeMethod<Uint8List>('appIcon', {'package': packageName});
  }

  Future<void> stopVpn() async {
    await _method.invokeMethod<void>('stopVpn');
  }

  Future<bool> setMode(ProxyMode mode) async {
    return await _method.invokeMethod<bool>('setMode', {'mode': mode.wire}) ?? false;
  }

  Future<List<ProxyGroup>> queryProxies() async {
    final json = await _method.invokeMethod<String>('queryProxies');
    return ProxyGroup.parseList(json);
  }

  /// 读取当前生效的分流规则（用于推断默认分流分组）。
  Future<List<ProxyRule>> queryRules() async {
    final json = await _method.invokeMethod<String>('queryRules');
    return ProxyRule.parseList(json);
  }

  Future<ConnectionsSnapshot> queryConnections() async {
    final json = await _method.invokeMethod<String>('queryConnections');
    return ConnectionsSnapshot.fromJson(json);
  }

  Future<TrafficInfo> queryTraffic() async {
    final json = await _method.invokeMethod<String>('queryTraffic');
    if (json == null || json.isEmpty) return const TrafficInfo();
    final decoded = jsonDecode(json);
    if (decoded is! Map) return const TrafficInfo();
    return TrafficInfo.fromMap(Map<String, dynamic>.from(decoded));
  }

  Future<bool> selectProxy(String group, String name) async {
    return await _method.invokeMethod<bool>('selectProxy', {'group': group, 'name': name}) ?? false;
  }

  /// 对单个节点测延迟；返回测得的延迟（ms），超时返回 65535，不支持或失败返回 0。
  Future<int> testNodeDelay(String name) async {
    final groups = await healthCheck(group: name, concurrency: 1);
    for (final g in groups) {
      for (final node in g.proxies) {
        if (node.name == name) return node.delay;
      }
    }
    return 0;
  }

  /// 对代理组或全部节点测延迟；返回刷新后的代理组列表。
  Future<List<ProxyGroup>> healthCheck({String group = '', int concurrency = 20}) async {
    final json = await _method.invokeMethod<String>('healthCheck', {
      'group': group,
      'concurrency': concurrency,
    });
    return ProxyGroup.parseList(json);
  }

  Future<bool> closeConnection(String id) async {
    return await _method.invokeMethod<bool>('closeConnection', {'id': id}) ?? false;
  }

  Future<void> closeAllConnections() async {
    await _method.invokeMethod<void>('closeAllConnections');
  }

  Future<bool> updateProvider(String type, String name) async {
    return await _method.invokeMethod<bool>('updateProvider', {'type': type, 'name': name}) ?? false;
  }

  /// 校验配置文件；返回 null 表示合法，否则返回错误信息。
  Future<String?> validateConfig(String path) async {
    return await _method.invokeMethod<String>('validateConfig', {'path': path});
  }

  /// 热加载配置（不重启 VPN）。
  Future<String?> loadConfig(String path) async {
    return await _method.invokeMethod<String>('loadConfig', {'path': path});
  }
}
