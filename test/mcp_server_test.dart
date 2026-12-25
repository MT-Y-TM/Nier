import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nier/services/mcp_guide.dart';
import 'package:nier/services/mcp_server.dart';

void main() {
  group('NierMcpServer Streamable HTTP', () {
    late NierMcpServer server;
    late String token;
    late Uri endpoint;

    setUp(() async {
      token = 'test-secret-token-123';
      server = NierMcpServer(
        serverVersion: '0.1.19',
        onCallTool: (name, args) async {
          if (name == 'nier_help') {
            return McpToolResult.ok(buildMcpHelpText(args['topic'] as String?));
          }
          return McpToolResult.ok({'tool': name, 'args': args});
        },
      );
      await server.start(host: '127.0.0.1', port: 0, token: token);
      endpoint = Uri.parse('http://127.0.0.1:${server.boundPort}/mcp');
    });

    tearDown(() async {
      await server.stop();
    });

    Future<({int status, Map<String, dynamic> json})> postRpc(
      Map<String, dynamic> payload, {
      String? authHeader,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.postUrl(endpoint);
        req.headers.contentType = ContentType.json;
        if (authHeader != null) {
          req.headers.set(HttpHeaders.authorizationHeader, authHeader);
        }
        req.write(jsonEncode(payload));
        final res = await req.close();
        final text = await utf8.decoder.bind(res).join();
        return (
          status: res.statusCode,
          json: text.isEmpty
              ? <String, dynamic>{}
              : jsonDecode(text) as Map<String, dynamic>,
        );
      } finally {
        client.close(force: true);
      }
    }

    test('rejects missing or invalid Bearer token', () async {
      final missing = await postRpc({'jsonrpc': '2.0', 'id': 1, 'method': 'ping'});
      expect(missing.status, HttpStatus.unauthorized);

      final wrong = await postRpc(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
        authHeader: 'Bearer wrong',
      );
      expect(wrong.status, HttpStatus.unauthorized);
    });

    test('initialize returns serverInfo and built-in instructions', () async {
      server.updateVersion('0.2.1');
      final reply = await postRpc(
        {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {}},
        authHeader: 'Bearer $token',
      );
      expect(reply.status, HttpStatus.ok);
      final result = reply.json['result'] as Map<String, dynamic>;
      expect(result['protocolVersion'], NierMcpServer.protocolVersion);
      final info = result['serverInfo'] as Map;
      expect(info['name'], 'nier');
      expect(info['version'], '0.2.1');
      expect(result['instructions'], isA<String>());
      expect((result['instructions'] as String).contains('nier_help'), isTrue);
    });

    test('tools/list exposes nier_help and core control tools', () async {
      final reply = await postRpc(
        {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
        authHeader: 'Bearer $token',
      );
      expect(reply.status, HttpStatus.ok);
      final tools = (reply.json['result']['tools'] as List)
          .cast<Map<String, dynamic>>()
          .map((t) => t['name'] as String)
          .toSet();
      expect(
        tools,
        containsAll([
          'nier_help',
          'nier_get_status',
          'nier_set_running',
          'nier_set_mode',
          'nier_list_profiles',
          'nier_switch_profile',
          'nier_list_proxies',
          'nier_select_proxy',
          'nier_test_delay',
          'nier_get_connections',
          'nier_close_connections',
          'nier_get_recent_logs',
          'nier_list_rules',
          'nier_validate_rules',
          'nier_list_overrides',
          'nier_save_override',
          'nier_delete_override',
        ]),
      );
    });

    test('tools/call executes nier_help and returns topic manual', () async {
      final reply = await postRpc(
        {
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'nier_help',
            'arguments': {'topic': 'troubleshooting'},
          },
        },
        authHeader: 'Bearer $token',
      );
      expect(reply.status, HttpStatus.ok);
      final content = (reply.json['result']['content'] as List).first as Map;
      expect(content['text'], contains('排障顺序'));
    });

    test('notifications return 202 with empty body', () async {
      final reply = await postRpc(
        {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
        authHeader: 'Bearer $token',
      );
      expect(reply.status, HttpStatus.accepted);
      expect(reply.json, isEmpty);
    });

    test('token rotation takes effect immediately without restart', () async {
      server.updateToken('rotated-token');
      final oldAuth = await postRpc(
        {'jsonrpc': '2.0', 'id': 4, 'method': 'ping'},
        authHeader: 'Bearer $token',
      );
      expect(oldAuth.status, HttpStatus.unauthorized);

      final newAuth = await postRpc(
        {'jsonrpc': '2.0', 'id': 5, 'method': 'ping'},
        authHeader: 'Bearer rotated-token',
      );
      expect(newAuth.status, HttpStatus.ok);
    });
  });
}
