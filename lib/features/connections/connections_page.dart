import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';

/// 连接页：查看活动连接并支持断开。
class ConnectionsPage extends ConsumerStatefulWidget {
  const ConnectionsPage({super.key});

  @override
  ConsumerState<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends ConsumerState<ConnectionsPage> {
  Timer? _timer;
  ConnectionsSnapshot _snapshot = const ConnectionsSnapshot();
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final status = ref.read(coreControllerProvider).status;
    if (status.state != CoreState.running) {
      if (mounted) setState(() => _snapshot = const ConnectionsSnapshot());
      return;
    }
    if (_loading) return;
    _loading = true;
    try {
      final snapshot = await ref.read(bridgeProvider).queryConnections();
      if (mounted) setState(() => _snapshot = snapshot);
    } catch (_) {
      // 忽略单次查询失败
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = ref.watch(coreControllerProvider.select((s) => s.status.state == CoreState.running));

    if (!running) {
      return _hint(theme, '未连接', '连接 VPN 后这里会显示实时连接');
    }

    final connections = _snapshot.connections;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          Row(
            children: [
              Text('连接', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Text('${connections.length}', style: theme.textTheme.bodyMedium),
              const Spacer(),
              TextButton.icon(
                onPressed: () async {
                  await ref.read(bridgeProvider).closeAllConnections();
                  await _refresh();
                },
                icon: const Icon(Icons.clear_all, size: 18),
                label: const Text('全部断开'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '上传 ${TrafficInfo.formatBytes(_snapshot.uploadTotal)} · 下载 ${TrafficInfo.formatBytes(_snapshot.downloadTotal)} · 内存 ${TrafficInfo.formatBytes(_snapshot.memory)}',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          if (connections.isEmpty)
            _hint(theme, '暂无连接', '有流量经过内核时会出现连接记录')
          else
            for (final conn in connections) ...[
              _ConnectionTile(
                conn: conn,
                onClose: () async {
                  await ref.read(bridgeProvider).closeConnection(conn.id);
                  await _refresh();
                },
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }

  Widget _hint(ThemeData theme, String title, String description) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.swap_vert, size: 56, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              description,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionTile extends StatelessWidget {
  const _ConnectionTile({required this.conn, required this.onClose});

  final ConnectionInfo conn;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    conn.title,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${conn.network.toUpperCase()} · ${conn.rule.isEmpty ? conn.type : conn.rule}'
                    '${conn.rulePayload.isEmpty ? "" : " (${conn.rulePayload})"}',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (conn.chains.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      conn.chains,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    '↑ ${TrafficInfo.formatBytes(conn.upload)}  ↓ ${TrafficInfo.formatBytes(conn.download)}',
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onClose,
              icon: const Icon(Icons.close, size: 20),
              tooltip: '断开',
            ),
          ],
        ),
      ),
    );
  }
}
