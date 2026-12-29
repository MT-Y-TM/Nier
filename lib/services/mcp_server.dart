import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'mcp_guide.dart';
import 'mcp_log_store.dart';

/// 单个 MCP Tool 的定义与执行结果。
class McpToolResult {
  const McpToolResult.ok(this.data) : isError = false;
  const McpToolResult.error(this.data) : isError = true;

  final Object? data;
  final bool isError;

  Map<String, dynamic> toJson() {
    final text = data is String
        ? data as String
        : const JsonEncoder.withIndent('  ').convert(data);
    return {
      'content': [
        {'type': 'text', 'text': text},
      ],
      if (isError) 'isError': true,
    };
  }
}

typedef McpToolHandler = Future<McpToolResult> Function(
  String toolName,
  Map<String, dynamic> arguments,
);

typedef McpAuditLogger = void Function(McpCallLogEntry entry);

/// 内置轻量级 MCP Streamable HTTP Server（仅依赖 `dart:io`）。
///
/// 零额外可执行文件，Android 与 Windows 共用同一套实现。
class NierMcpServer {
  NierMcpServer({
    required this.onCallTool,
    this.onAuditLog,
    String serverVersion = '',
  }) : _serverVersion = serverVersion;

  static const String protocolVersion = '2025-03-26';

  final McpToolHandler onCallTool;
  final McpAuditLogger? onAuditLog;
  final Map<String, String> _knownClients = {};
  String _serverVersion;

  String get serverVersion => _serverVersion;

  void updateVersion(String version) {
    _serverVersion = version.trim();
  }

  HttpServer? _server;
  String _token = '';

  bool get isRunning => _server != null;
  int? get boundPort => _server?.port;
  String? get boundAddress => _server?.address.address;

  /// 所有对外暴露的 MCP Tools（含完整自描述与 JSON Schema）。
  static const List<Map<String, dynamic>> toolDefinitions = [
    {
      'name': 'nier_help',
      'description': '获取 Nier MCP 使用说明。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'topic': {
            'type': 'string',
            'enum': ['overview', 'quickstart', 'overrides', 'troubleshooting', 'tools'],
            'description': '默认 overview。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_get_status',
      'description': '获取 Nier 当前运行状态、代理模式（direct/rule/global）、当前订阅、流量速率与累计流量，以及实际生效的出口节点。',
      'inputSchema': {
        'type': 'object',
        'properties': {},
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_set_running',
      'description': '启动或停止 Nier 代理服务。注意：停止代理可能中断依赖代理的网络连接，仅在用户明确要求时停止。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'running': {
            'type': 'boolean',
            'description': 'true 启动代理，false 停止代理。',
          },
          'profile_id': {
            'type': 'string',
            'description': '启动时可选指定订阅 ID；省略则使用当前订阅。',
          },
        },
        'required': ['running'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_set_mode',
      'description': '实时切换代理模式：rule（规则分流）、global（全局代理）或 direct（直连）。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'mode': {
            'type': 'string',
            'enum': ['direct', 'rule', 'global'],
            'description': '目标代理模式。',
          },
        },
        'required': ['mode'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_list_profiles',
      'description': '列出全部订阅配置（含 ID、名称、是否为当前订阅、更新时间及剩余流量信息）。',
      'inputSchema': {
        'type': 'object',
        'properties': {},
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_switch_profile',
      'description': '切换当前使用的订阅配置。若代理正在运行，会自动热重载新配置。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'profile_id': {
            'type': 'string',
            'description': '目标订阅 ID（可从 nier_list_profiles 获取）。',
          },
        },
        'required': ['profile_id'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_list_proxies',
      'description': '查看代理组列表、各组当前选中的节点以及各节点最近延迟（ms；65535 表示超时，0 表示未测速）。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'group': {
            'type': 'string',
            'description': '可选：只返回指定名称的代理组。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_select_proxy',
      'description': '切换指定代理组的节点，并持久化记忆该选择，同时同步刷新 Nier 客户端界面。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'group': {
            'type': 'string',
            'description': '代理组名称（必须与 nier_list_proxies 返回一致）。',
          },
          'node': {
            'type': 'string',
            'description': '目标节点名称。',
          },
        },
        'required': ['group', 'node'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_test_delay',
      'description': '测试节点延迟。传 node 测试单个节点；传 group 测试该代理组；都不传则测试全部节点（注意避免短时间反复全量测速）。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'group': {
            'type': 'string',
            'description': '可选：要测速的代理组名称。',
          },
          'node': {
            'type': 'string',
            'description': '可选：要测速的单个节点名称。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_get_connections',
      'description': '查看当前活跃连接快照，可按域名/IP/进程关键字过滤并限制返回条数。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'search': {
            'type': 'string',
            'description': '可选：按主机名、目标 IP、规则或代理链模糊过滤。',
          },
          'limit': {
            'type': 'integer',
            'minimum': 1,
            'maximum': 200,
            'description': '可选：最大返回条数，默认 50。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_close_connections',
      'description': '关闭指定的活跃连接；若不传 id，则关闭全部活跃连接。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'id': {
            'type': 'string',
            'description': '可选：要关闭的连接 ID（可从 nier_get_connections 获取）。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_get_recent_logs',
      'description': '获取 Nier 最近的内核运行日志，方便排查连接失败、超时或规则异常。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'limit': {
            'type': 'integer',
            'minimum': 1,
            'maximum': 200,
            'description': '可选：返回最近条数，默认 50。',
          },
          'level': {
            'type': 'string',
            'enum': ['all', 'debug', 'info', 'warning', 'error'],
            'description': '可选：最低日志级别过滤，默认 all。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_list_rules',
      'description': '查看运行中内核当前生效的分流规则，可按关键词过滤。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'search': {
            'type': 'string',
            'description': '可选：按规则类型、匹配内容或出口分组模糊过滤。',
          },
          'limit': {
            'type': 'integer',
            'minimum': 1,
            'maximum': 500,
            'description': '可选：最大返回条数，默认 100。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_validate_rules',
      'description': '按 mihomo 规则语法校验规则列表（不修改配置）。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'rules': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '待校验的规则行列表。',
          },
          'check_actions': {
            'type': 'boolean',
            'description': '可选：是否校验出口分组是否存在于当前运行配置中，默认 false。',
          },
        },
        'required': ['rules'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_list_overrides',
      'description': '列出全部覆写模块及其启用、全局、挂载订阅信息；可选包含 YAML 内容。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'include_content': {
            'type': 'boolean',
            'description': '可选：是否返回每个模块的 YAML 内容，默认 false。',
          },
          'id': {
            'type': 'string',
            'description': '可选：只返回指定 ID 的覆写模块（默认包含内容）。',
          },
        },
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_save_override',
      'description': '新建或更新覆写模块（YAML），保存前自动校验。需设 global=true 或传 profile_ids 挂载到订阅才会生效；默认 apply=true 自动热重载。详见 nier_help(topic="overrides")。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'id': {
            'type': 'string',
            'description': '可选：传入则为更新已有模块，省略则为新建模块。',
          },
          'name': {
            'type': 'string',
            'description': '模块名称（新建时建议提供）。',
          },
          'content': {
            'type': 'string',
            'description': 'Nier 覆写 YAML 内容（支持 rules.prepend/append/remove、routing-templates、dns、tun、general、proxy-groups、custom）。',
          },
          'enabled': {
            'type': 'boolean',
            'description': '可选：是否启用该模块。',
          },
          'global': {
            'type': 'boolean',
            'description': '可选：是否设为全局应用到所有订阅。',
          },
          'profile_ids': {
            'type': 'array',
            'items': {'type': 'string'},
            'description': '可选：挂载到的订阅 ID 列表（仅在传此字段时更新挂载）。',
          },
          'apply': {
            'type': 'boolean',
            'description': '可选：保存后若代理正在运行是否自动热重载当前配置，默认 true。',
          },
        },
        'required': ['content'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'nier_delete_override',
      'description': '删除指定覆写模块；默认在代理运行时自动热重载。',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'id': {
            'type': 'string',
            'description': '要删除的覆写模块 ID。',
          },
          'apply': {
            'type': 'boolean',
            'description': '可选：删除后若代理正在运行是否自动热重载，默认 true。',
          },
        },
        'required': ['id'],
        'additionalProperties': false,
      },
    },
  ];

  Future<void> start({
    required String host,
    required int port,
    required String token,
  }) async {
    await stop();
    _token = token.trim();
    final address =
        host == '0.0.0.0' ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4;
    final server = await HttpServer.bind(address, port, shared: false);
    _server = server;
    unawaited(
      server.forEach((request) {
        unawaited(_handleRequest(request));
      }),
    );
  }

  void updateToken(String token) {
    _token = token.trim();
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set(
      'Access-Control-Allow-Headers',
      'Authorization, Content-Type, Accept, Mcp-Session-Id',
    );
    response.headers.set('Access-Control-Allow-Methods', 'POST, GET, OPTIONS');

    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }

    if (request.uri.path != '/mcp') {
      response.statusCode = HttpStatus.notFound;
      await _writeJson(response, {'error': 'Not Found'});
      return;
    }

    final remoteIp = request.connectionInfo?.remoteAddress.address ?? '';
    final userAgent =
        (request.headers.value(HttpHeaders.userAgentHeader) ?? '').trim();
    final origin = (request.headers.value('origin') ?? '').trim();
    final clientKey = '$remoteIp|$userAgent';
    final callerLabel = _formatCaller(
      clientKey: clientKey,
      remoteIp: remoteIp,
      userAgent: userAgent,
      origin: origin,
    );

    if (!_isAuthorized(request.headers.value(HttpHeaders.authorizationHeader))) {
      onAuditLog?.call(
        McpCallLogEntry(
          timestamp: DateTime.now(),
          caller: callerLabel,
          remote: remoteIp,
          method: 'auth_failed',
          ok: false,
          error: 'Unauthorized',
          durationMs: 0,
        ),
      );
      response.statusCode = HttpStatus.unauthorized;
      response.headers.set(HttpHeaders.wwwAuthenticateHeader, 'Bearer');
      await _writeJson(response, {'error': 'Unauthorized'});
      return;
    }

    if (request.method == 'GET' || request.method == 'DELETE') {
      // Streamable HTTP 无状态模式：不提供独立 SSE 推送流，返回 405。
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'POST, OPTIONS');
      await response.close();
      return;
    }

    if (request.method != 'POST') {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'POST, OPTIONS');
      await response.close();
      return;
    }

    Object? decoded;
    try {
      final body = await utf8.decoder.bind(request).join();
      if (body.trim().isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        await _writeJson(
          response,
          _rpcError(null, -32700, 'Empty request body'),
        );
        return;
      }
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      response.statusCode = HttpStatus.badRequest;
      await _writeJson(response, _rpcError(null, -32700, 'Parse error: $e'));
      return;
    }

    if (decoded is List) {
      final results = <Map<String, dynamic>>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final reply = await _dispatchRpc(
            item,
            clientKey: clientKey,
            remoteIp: remoteIp,
            userAgent: userAgent,
            origin: origin,
          );
          if (reply != null) results.add(reply);
        } else if (item is Map) {
          final reply = await _dispatchRpc(
            Map<String, dynamic>.from(item),
            clientKey: clientKey,
            remoteIp: remoteIp,
            userAgent: userAgent,
            origin: origin,
          );
          if (reply != null) results.add(reply);
        } else {
          results.add(_rpcError(null, -32600, 'Invalid Request'));
        }
      }
      if (results.isEmpty) {
        response.statusCode = HttpStatus.accepted;
        await response.close();
        return;
      }
      await _writeJson(response, results);
      return;
    }

    if (decoded is Map) {
      final reply = await _dispatchRpc(
        Map<String, dynamic>.from(decoded),
        clientKey: clientKey,
        remoteIp: remoteIp,
        userAgent: userAgent,
        origin: origin,
      );
      if (reply == null) {
        response.statusCode = HttpStatus.accepted;
        await response.close();
        return;
      }
      await _writeJson(response, reply);
      return;
    }

    response.statusCode = HttpStatus.badRequest;
    await _writeJson(response, _rpcError(null, -32600, 'Invalid Request'));
  }

  String _formatCaller({
    required String clientKey,
    required String remoteIp,
    required String userAgent,
    required String origin,
  }) {
    final known = _knownClients[clientKey];
    if (known != null && known.isNotEmpty) return known;
    if (origin.isNotEmpty) return origin;
    if (userAgent.isNotEmpty) return userAgent;
    return remoteIp.isEmpty ? 'unknown' : remoteIp;
  }

  String _summarizeArgs(Map<String, dynamic> args) {
    if (args.isEmpty) return '';
    final encoded = jsonEncode(args);
    return encoded.length <= 240
        ? encoded
        : '${encoded.substring(0, 240)}…';
  }

  Future<Map<String, dynamic>?> _dispatchRpc(
    Map<String, dynamic> msg, {
    required String clientKey,
    required String remoteIp,
    required String userAgent,
    required String origin,
  }) async {
    final hasId = msg.containsKey('id');
    final id = msg['id'];
    final method = msg['method'];
    final rawParams = msg['params'];
    final params = rawParams is Map
        ? Map<String, dynamic>.from(rawParams)
        : const <String, dynamic>{};

    if (method is! String || method.isEmpty) {
      return hasId ? _rpcError(id, -32600, 'Invalid Request') : null;
    }

    // Notifications（无 id）不返回响应体。
    if (!hasId || method.startsWith('notifications/')) {
      return null;
    }

    final sw = Stopwatch()..start();
    try {
      switch (method) {
        case 'initialize':
          final clientInfo = params['clientInfo'];
          if (clientInfo is Map) {
            final name = clientInfo['name']?.toString().trim() ?? '';
            final ver = clientInfo['version']?.toString().trim() ?? '';
            if (name.isNotEmpty) {
              _knownClients[clientKey] = ver.isEmpty ? name : '$name/$ver';
            }
          }
          final reply = _rpcResult(id, {
            'protocolVersion': protocolVersion,
            'capabilities': {
              'tools': {'listChanged': false},
            },
            'serverInfo': {
              'name': 'nier',
              'version': _serverVersion,
            },
            'instructions': mcpServerInstructions.trim(),
          });
          onAuditLog?.call(
            McpCallLogEntry(
              timestamp: DateTime.now(),
              caller: _formatCaller(
                clientKey: clientKey,
                remoteIp: remoteIp,
                userAgent: userAgent,
                origin: origin,
              ),
              remote: remoteIp,
              method: method,
              ok: true,
              durationMs: sw.elapsedMilliseconds,
            ),
          );
          return reply;
        case 'ping':
          return _rpcResult(id, const <String, dynamic>{});
        case 'tools/list':
          onAuditLog?.call(
            McpCallLogEntry(
              timestamp: DateTime.now(),
              caller: _formatCaller(
                clientKey: clientKey,
                remoteIp: remoteIp,
                userAgent: userAgent,
                origin: origin,
              ),
              remote: remoteIp,
              method: method,
              ok: true,
              durationMs: sw.elapsedMilliseconds,
            ),
          );
          return _rpcResult(id, {'tools': toolDefinitions});
        case 'tools/call':
          final name = params['name'];
          if (name is! String || name.isEmpty) {
            return _rpcError(id, -32602, 'Missing tool name');
          }
          final rawArgs = params['arguments'];
          final args = rawArgs is Map
              ? Map<String, dynamic>.from(rawArgs)
              : const <String, dynamic>{};
          final result = await onCallTool(name, args);
          onAuditLog?.call(
            McpCallLogEntry(
              timestamp: DateTime.now(),
              caller: _formatCaller(
                clientKey: clientKey,
                remoteIp: remoteIp,
                userAgent: userAgent,
                origin: origin,
              ),
              remote: remoteIp,
              method: method,
              tool: name,
              argsSummary: _summarizeArgs(args),
              ok: !result.isError,
              error: result.isError ? result.data?.toString() : null,
              durationMs: sw.elapsedMilliseconds,
            ),
          );
          return _rpcResult(id, result.toJson());
        default:
          return _rpcError(id, -32601, 'Method not found: $method');
      }
    } catch (error) {
      onAuditLog?.call(
        McpCallLogEntry(
          timestamp: DateTime.now(),
          caller: _formatCaller(
            clientKey: clientKey,
            remoteIp: remoteIp,
            userAgent: userAgent,
            origin: origin,
          ),
          remote: remoteIp,
          method: method,
          tool: method == 'tools/call' ? params['name']?.toString() : null,
          ok: false,
          error: error.toString(),
          durationMs: sw.elapsedMilliseconds,
        ),
      );
      return _rpcError(id, -32603, 'Internal error: $error');
    }
  }

  bool _isAuthorized(String? header) {
    if (_token.isEmpty) return true;
    if (header == null) return false;
    const prefix = 'Bearer ';
    if (!header.startsWith(prefix)) return false;
    final provided = header.substring(prefix.length).trim();
    return _constantTimeEquals(provided, _token);
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    if (bytesA.length != bytesB.length) return false;
    var diff = 0;
    for (var i = 0; i < bytesA.length; i++) {
      diff |= bytesA[i] ^ bytesB[i];
    }
    return diff == 0;
  }

  static Map<String, dynamic> _rpcResult(Object? id, Object? result) => {
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      };

  static Map<String, dynamic> _rpcError(
    Object? id,
    int code,
    String message,
  ) =>
      {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': code, 'message': message},
      };

  static Future<void> _writeJson(HttpResponse response, Object body) async {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }
}
