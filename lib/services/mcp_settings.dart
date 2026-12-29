import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kMcpEnabledKey = 'nier.mcp.enabled';
const String _kMcpPortKey = 'nier.mcp.port';
const String _kMcpTokenKey = 'nier.mcp.token';
const String _kMcpAllowLanKey = 'nier.mcp.allowLan';
const String _kMcpMaxLogMbKey = 'nier.mcp.maxLogMb';

const int defaultMcpPort = 19780;
const int defaultMcpMaxLogMb = 10;
const int maxMcpLogMbLimit = 500;

/// 生成 32 位十六进制随机 Bearer Token。
String generateMcpToken() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// 内置 MCP 服务配置（跨端共用）。
class McpSettings {
  const McpSettings({
    this.enabled = false,
    this.port = defaultMcpPort,
    this.token = '',
    this.allowLan = false,
    this.maxLogMb = defaultMcpMaxLogMb,
  });

  final bool enabled;
  final int port;
  final String token;
  final bool allowLan;
  final int maxLogMb;

  int get safePort => port.clamp(1024, 65535);
  int get safeMaxLogMb => maxLogMb.clamp(1, maxMcpLogMbLimit);

  String get host => allowLan ? '0.0.0.0' : '127.0.0.1';

  String get endpointUrl => 'http://127.0.0.1:$safePort/mcp';

  /// 供用户直接粘贴到 Antigravity / Cursor / Claude Desktop 等客户端的配置片段。
  String get clientConfigJson {
    final map = <String, dynamic>{
      'mcpServers': {
        'nier': {
          'url': endpointUrl,
          'headers': {'Authorization': 'Bearer $token'},
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// 供支持 TOML 格式的 MCP 客户端直接粘贴的配置片段。
  String get clientConfigToml => '''
[mcp_servers.nier]
url = "$endpointUrl"
http_headers = { Authorization = "Bearer $token" }
'''.trim();

  McpSettings copyWith({
    bool? enabled,
    int? port,
    String? token,
    bool? allowLan,
    int? maxLogMb,
  }) {
    return McpSettings(
      enabled: enabled ?? this.enabled,
      port: port ?? this.port,
      token: token ?? this.token,
      allowLan: allowLan ?? this.allowLan,
      maxLogMb: maxLogMb ?? this.maxLogMb,
    );
  }
}

final mcpSettingsProvider =
    StateNotifierProvider<McpSettingsController, McpSettings>(
      (ref) => McpSettingsController(),
    );

class McpSettingsController extends StateNotifier<McpSettings> {
  McpSettingsController() : super(const McpSettings()) {
    _load();
  }

  bool _touched = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_touched || !mounted) return;
      final enabled = prefs.getBool(_kMcpEnabledKey) ?? false;
      final port = (prefs.getInt(_kMcpPortKey) ?? defaultMcpPort).clamp(
        1024,
        65535,
      );
      final allowLan = prefs.getBool(_kMcpAllowLanKey) ?? false;
      final maxLogMb = (prefs.getInt(_kMcpMaxLogMbKey) ?? defaultMcpMaxLogMb)
          .clamp(1, maxMcpLogMbLimit);
      var token = (prefs.getString(_kMcpTokenKey) ?? '').trim();
      if (token.isEmpty) {
        token = generateMcpToken();
        await prefs.setString(_kMcpTokenKey, token);
      }
      if (_touched || !mounted) return;
      state = McpSettings(
        enabled: enabled,
        port: port,
        token: token,
        allowLan: allowLan,
        maxLogMb: maxLogMb,
      );
    } catch (_) {
      if (!_touched && mounted && state.token.isEmpty) {
        state = state.copyWith(token: generateMcpToken());
      }
    }
  }

  Future<void> _save(McpSettings next) async {
    _touched = true;
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kMcpEnabledKey, next.enabled);
      await prefs.setInt(_kMcpPortKey, next.safePort);
      await prefs.setString(_kMcpTokenKey, next.token);
      await prefs.setBool(_kMcpAllowLanKey, next.allowLan);
      await prefs.setInt(_kMcpMaxLogMbKey, next.safeMaxLogMb);
    } catch (_) {
      // 忽略写入失败
    }
  }

  Future<void> setEnabled(bool enabled) {
    final token = state.token.isEmpty ? generateMcpToken() : state.token;
    return _save(state.copyWith(enabled: enabled, token: token));
  }

  Future<void> setPort(int port) {
    return _save(state.copyWith(port: port.clamp(1024, 65535)));
  }

  Future<void> setAllowLan(bool allowLan) {
    return _save(state.copyWith(allowLan: allowLan));
  }

  Future<void> setMaxLogMb(int mb) {
    return _save(state.copyWith(maxLogMb: mb.clamp(1, maxMcpLogMbLimit)));
  }

  Future<void> regenerateToken() {
    return _save(state.copyWith(token: generateMcpToken()));
  }
}
