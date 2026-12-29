import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../theme_system/theme_system.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../overrides/app_picker.dart';
import 'app_network_monitor_page.dart';

/// 连接排序字段。
enum ConnectionSortField {
  upSpeed('当前上传'),
  downSpeed('当前下载'),
  uploadTotal('累计上传'),
  downloadTotal('累计下载');

  const ConnectionSortField(this.label);
  final String label;
}

/// 连接页：查看活动连接并支持排序、断开。
class ConnectionsPage extends ConsumerStatefulWidget {
  const ConnectionsPage({super.key});

  @override
  ConsumerState<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends ConsumerState<ConnectionsPage> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  Timer? _timer;
  ConnectionsSnapshot _snapshot = const ConnectionsSnapshot();
  bool _loading = false;
  ConnectionSortField _sortField = ConnectionSortField.downloadTotal;
  bool _sortAscending = false;

  /// 上一次采样，用于估算每条连接的实时速度（字节/秒）。
  Map<String, ConnectionInfo> _previous = const {};
  DateTime? _previousAt;
  final Map<String, ({int up, int down})> _speeds = {};

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final status = ref.read(coreControllerProvider).status;
    if (status.state != CoreState.running) {
      if (mounted) {
        setState(() {
          _snapshot = const ConnectionsSnapshot();
          _previous = const {};
          _previousAt = null;
          _speeds.clear();
        });
      }
      return;
    }
    if (_loading) return;
    _loading = true;
    try {
      final snapshot = await ref.read(bridgeProvider).queryConnections();
      _updateSpeeds(snapshot);
      if (mounted) setState(() => _snapshot = snapshot);
    } catch (_) {
      // 忽略单次查询失败
    } finally {
      _loading = false;
    }
  }

  void _updateSpeeds(ConnectionsSnapshot snapshot) {
    final now = DateTime.now();
    final previousAt = _previousAt;
    final elapsedMs = previousAt == null ? 0 : now.difference(previousAt).inMilliseconds;
    if (previousAt == null || elapsedMs <= 0) {
      _previous = {for (final conn in snapshot.connections) conn.id: conn};
      _previousAt = now;
      return;
    }
    final seconds = elapsedMs / 1000.0;
    _speeds.clear();
    for (final conn in snapshot.connections) {
      final previous = _previous[conn.id];
      if (previous == null) {
        _speeds[conn.id] = (up: 0, down: 0);
        continue;
      }
      final up = ((conn.upload - previous.upload) / seconds).round().clamp(0, 1 << 40).toInt();
      final down = ((conn.download - previous.download) / seconds).round().clamp(0, 1 << 40).toInt();
      _speeds[conn.id] = (up: up, down: down);
    }
    _previous = {for (final conn in snapshot.connections) conn.id: conn};
    _previousAt = now;
  }

  int _speedUp(ConnectionInfo conn) => _speeds[conn.id]?.up ?? 0;

  int _speedDown(ConnectionInfo conn) => _speeds[conn.id]?.down ?? 0;

  List<ConnectionInfo> _sorted(List<ConnectionInfo> connections) {
    final list = [...connections];
    int compare(ConnectionInfo a, ConnectionInfo b) {
      final asc = switch (_sortField) {
        ConnectionSortField.upSpeed => _speedUp(a).compareTo(_speedUp(b)),
        ConnectionSortField.downSpeed => _speedDown(a).compareTo(_speedDown(b)),
        ConnectionSortField.uploadTotal => a.upload.compareTo(b.upload),
        ConnectionSortField.downloadTotal => a.download.compareTo(b.download),
      };
      final directed = _sortAscending ? asc : -asc;
      return directed != 0 ? directed : a.title.compareTo(b.title);
    }

    list.sort(compare);
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running =
        ref.watch(coreControllerProvider.select((s) => s.status.state == CoreState.running));

    if (!running) {
      return _hint(theme, '未连接', '连接 VPN 后这里会显示实时连接');
    }

    final allConnections = _snapshot.connections;
    final connections = _sorted(
      allConnections.where((conn) => conn.matchesSearch(_query)).toList(),
    );
    return Column(
      children: [
        Padding(
          padding: AppLayout.pagePadding(context, top: 16, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () async {
                      final app = await showSingleAppPicker(context);
                      if (app == null || !context.mounted) return;
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AppNetworkMonitorPage(app: app),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '连接',
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.radar_outlined,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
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
              const SizedBox(height: 8),
              GlassTextField(
                controller: _searchCtrl,
                onChanged: (value) => setState(() => _query = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索连接（域名 / IP / 规则 / 链路）',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close, size: 18),
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  PopupMenuButton<ConnectionSortField>(
                    tooltip: '排序条件',
                    initialValue: _sortField,
                    onSelected: (value) => setState(() => _sortField = value),
                    itemBuilder: (context) => [
                      for (final value in ConnectionSortField.values)
                        PopupMenuItem<ConnectionSortField>(
                          value: value,
                          child: Row(
                            children: [
                              Expanded(child: Text(value.label)),
                              if (value == _sortField) const Icon(Icons.check, size: 18),
                            ],
                          ),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.sort, size: 18),
                          const SizedBox(width: 6),
                          Text('按 ${_sortField.label}', style: theme.textTheme.bodySmall),
                          const Icon(Icons.arrow_drop_down, size: 18),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _sortAscending = !_sortAscending),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _sortAscending ? Icons.arrow_upward : Icons.arrow_downward,
                            size: 16,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _sortAscending ? '升序' : '降序',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: AppLayout.pagePadding(context, top: 4),
              children: [
                if (allConnections.isEmpty)
                  _hint(theme, '暂无连接', '有流量经过内核时会出现连接记录')
                else if (connections.isEmpty)
                  _hint(theme, '没有匹配的连接', '换个关键词试试，支持域名、IP、规则、链路与网络类型')
                else
                  for (var i = 0; i < connections.length; i++) ...[
                    FancyReveal(
                      index: i,
                      child: _ConnectionTile(
                        conn: connections[i],
                        upSpeed: _speedUp(connections[i]),
                        downSpeed: _speedDown(connections[i]),
                        onClose: () async {
                          await ref.read(bridgeProvider).closeConnection(connections[i].id);
                          await _refresh();
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _hint(ThemeData theme, String title, String description) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FancyReveal(
              index: 0,
              child: Icon(Icons.swap_vert, size: 56, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FancyReveal(
              index: 1,
              child: Text(title, style: theme.textTheme.titleMedium),
            ),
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
  const _ConnectionTile({
    required this.conn,
    required this.upSpeed,
    required this.downSpeed,
    required this.onClose,
  });

  final ConnectionInfo conn;
  final int upSpeed;
  final int downSpeed;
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
                  Wrap(
                    spacing: 14,
                    runSpacing: 2,
                    children: [
                      Text(
                        '↑ ${TrafficInfo.formatBytes(upSpeed)}/s',
                        style: theme.textTheme.labelSmall?.copyWith(color: scheme.primary),
                      ),
                      Text(
                        '↓ ${TrafficInfo.formatBytes(downSpeed)}/s',
                        style: theme.textTheme.labelSmall?.copyWith(color: scheme.primary),
                      ),
                      Text(
                        '累计 ↑ ${TrafficInfo.formatBytes(conn.upload)} · ↓ ${TrafficInfo.formatBytes(conn.download)}',
                        style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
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
