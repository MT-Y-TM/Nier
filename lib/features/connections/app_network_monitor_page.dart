import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';
import '../../models/override_module.dart';
import '../../providers.dart';
import '../../services/app_routing_settings.dart';
import '../../services/config_composer.dart';
import '../../services/override_store.dart';
import '../../services/profile_store.dart';
import '../../services/routing_templates.dart';
import '../../ui/app_layout.dart';
import '../../ui/nier_menu.dart';
import '../../ui/nier_select.dart';

enum _MonitorView { uniqueDomains, rawLogs }

enum _ChainFilter { all, direct, proxy, reject }

class _DomainAggregate {
  _DomainAggregate({
    required this.host,
    required this.lastChain,
    required this.lastRule,
    required this.lastNetwork,
    required this.lastSeen,
  });

  final String host;
  String lastChain;
  String lastRule;
  String lastNetwork;
  DateTime lastSeen;
  int hitCount = 1;
  int upload = 0;
  int download = 0;

  bool get isDirect => lastChain.toUpperCase().contains('DIRECT');
  bool get isReject => lastChain.toUpperCase().contains('REJECT');
}

class _RawLogRecord {
  const _RawLogRecord({
    required this.key,
    required this.host,
    required this.network,
    required this.chain,
    required this.rule,
    required this.upload,
    required this.download,
    required this.seenAt,
  });

  final String key;
  final String host;
  final String network;
  final String chain;
  final String rule;
  final int upload;
  final int download;
  final DateTime seenAt;
}

/// 标记当前是否有单应用网络监控页处于打开状态。
/// 打开期间即使应用切到后台（例如 Android 无小窗模式切去目标应用复现请求），
/// 也保留页面路由与后台轮询，避免切回 Nier 时监控页被卸载清空。
final appMonitorActiveProvider = StateProvider<bool>((ref) => false);

/// 跨平台单应用网络监控页：
/// 仅针对选中的单个应用采集连接记录、自动去重域名、支持快速多选并导出为
/// 新建覆写模块或合并入已有覆写模块的自定义分流模板。
class AppNetworkMonitorPage extends ConsumerStatefulWidget {
  const AppNetworkMonitorPage({super.key, required this.app});

  final InstalledApp app;

  @override
  ConsumerState<AppNetworkMonitorPage> createState() =>
      _AppNetworkMonitorPageState();
}

class _AppNetworkMonitorPageState extends ConsumerState<AppNetworkMonitorPage> {
  static const int _maxUniqueDomains = 500;
  static const int _maxRawLogs = 300;

  final _searchCtrl = TextEditingController();
  final Map<String, _DomainAggregate> _domains = {};
  final List<_RawLogRecord> _rawLogs = [];
  final Set<String> _seenConnIds = {};
  final Set<String> _selectedHosts = {};
  final Map<String, ({int up, int down})> _connBytes = {};

  Timer? _timer;
  bool _polling = false;
  bool _paused = false;
  bool _sawAnyWithoutProcess = false;
  _MonitorView _view = _MonitorView.uniqueDomains;
  _ChainFilter _chainFilter = _ChainFilter.all;
  StateController<bool>? _monitorActiveCtrl;

  @override
  void initState() {
    super.initState();
    _monitorActiveCtrl = ref.read(appMonitorActiveProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _monitorActiveCtrl?.state = true;
    });
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void dispose() {
    final ctrl = _monitorActiveCtrl;
    if (ctrl != null) {
      Future.microtask(() => ctrl.state = false);
    }
    _timer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _poll() async {
    if (_paused || _polling) return;
    if (ref.read(coreControllerProvider).status.state != CoreState.running) {
      return;
    }
    _polling = true;
    try {
      final snapshot = await ref.read(bridgeProvider).queryConnections();
      if (!mounted || _paused) return;
      final now = DateTime.now();
      var anyMissingProcess = false;
      var changed = false;

      for (final conn in snapshot.connections) {
        if (conn.process.isEmpty && conn.processPath.isEmpty) {
          anyMissingProcess = true;
        }
        if (!conn.matchesApp(widget.app.packageName)) continue;

        final targetHost = _extractHostKey(conn);
        if (targetHost.isEmpty) continue;
        final isNewConn = _seenConnIds.add(conn.id);
        final prev = _connBytes[conn.id];
        final deltaUp = prev == null
            ? conn.upload
            : (conn.upload - prev.up).clamp(0, 1 << 40).toInt();
        final deltaDown = prev == null
            ? conn.download
            : (conn.download - prev.down).clamp(0, 1 << 40).toInt();
        _connBytes[conn.id] = (up: conn.upload, down: conn.download);

        final agg = _domains[targetHost];
        if (agg == null) {
          if (_domains.length >= _maxUniqueDomains) {
            final oldestKey = _domains.entries
                .reduce((a, b) => a.value.lastSeen.isBefore(b.value.lastSeen) ? a : b)
                .key;
            _domains.remove(oldestKey);
          }
          _domains[targetHost] = _DomainAggregate(
            host: targetHost,
            lastChain: conn.chains,
            lastRule: conn.rule.isEmpty ? '-' : conn.rule,
            lastNetwork: conn.network.toUpperCase(),
            lastSeen: now,
          )
            ..upload = deltaUp
            ..download = deltaDown;
          changed = true;
        } else {
          if (isNewConn) agg.hitCount++;
          agg.upload += deltaUp;
          agg.download += deltaDown;
          agg.lastChain = conn.chains;
          agg.lastRule = conn.rule.isEmpty ? '-' : conn.rule;
          agg.lastNetwork = conn.network.toUpperCase();
          agg.lastSeen = now;
          if (isNewConn || deltaUp > 0 || deltaDown > 0) changed = true;
        }

        if (isNewConn) {
          _rawLogs.insert(
            0,
            _RawLogRecord(
              key: conn.id,
              host: targetHost,
              network: conn.network.toUpperCase(),
              chain: conn.chains,
              rule: conn.rule.isEmpty ? '-' : conn.rule,
              upload: conn.upload,
              download: conn.download,
              seenAt: now,
            ),
          );
          if (_rawLogs.length > _maxRawLogs) {
            _rawLogs.removeRange(_maxRawLogs, _rawLogs.length);
          }
          changed = true;
        }
      }

      if (anyMissingProcess != _sawAnyWithoutProcess) {
        _sawAnyWithoutProcess = anyMissingProcess;
        changed = true;
      }
      if (changed && mounted) setState(() {});
    } catch (_) {
      // 单次轮询失败忽略
    } finally {
      _polling = false;
    }
  }

  String _extractHostKey(ConnectionInfo conn) {
    if (conn.host.trim().isNotEmpty) return conn.host.trim().toLowerCase();
    final dest = conn.destination.trim();
    if (dest.isEmpty) return '';
    // IPv6 `[addr]:port` or IPv4 `ip:port`
    if (dest.startsWith('[')) {
      final end = dest.indexOf(']');
      return end > 1 ? dest.substring(1, end) : dest;
    }
    final colon = dest.lastIndexOf(':');
    return colon > 0 ? dest.substring(0, colon) : dest;
  }

  List<_DomainAggregate> get _filteredDomains {
    final q = _searchCtrl.text.trim().toLowerCase();
    final list = _domains.values.where((d) {
      switch (_chainFilter) {
        case _ChainFilter.direct:
          if (!d.isDirect) return false;
          break;
        case _ChainFilter.proxy:
          if (d.isDirect || d.isReject) return false;
          break;
        case _ChainFilter.reject:
          if (!d.isReject) return false;
          break;
        case _ChainFilter.all:
          break;
      }
      if (q.isEmpty) return true;
      return d.host.contains(q) ||
          d.lastChain.toLowerCase().contains(q) ||
          d.lastRule.toLowerCase().contains(q);
    }).toList();
    list.sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
    return list;
  }

  List<_RawLogRecord> get _filteredLogs {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return _rawLogs;
    return _rawLogs
        .where(
          (e) =>
              e.host.contains(q) ||
              e.chain.toLowerCase().contains(q) ||
              e.rule.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  void _clear() {
    setState(() {
      _domains.clear();
      _rawLogs.clear();
      _seenConnIds.clear();
      _connBytes.clear();
      _selectedHosts.clear();
    });
  }

  Future<void> _exportToOverride() async {
    if (_selectedHosts.isEmpty) return;
    final store = await OverrideStore.instance();
    final modules = store.modules;
    final groupTargets = <String>{'DIRECT', 'REJECT'};
    try {
      final groups = await ref.read(bridgeProvider).queryProxies();
      for (final g in groups) {
        if (g.name.trim().isNotEmpty && !g.hidden) {
          groupTargets.add(g.name.trim());
        }
      }
    } catch (_) {}

    if (!mounted) return;
    final result = await showDialog<_ExportResult>(
      context: context,
      builder: (_) => _ExportOverrideDialog(
        defaultName: '${widget.app.label}-分流',
        selectedDomainsCount: _selectedHosts.length,
        modules: modules,
        targets: groupTargets.toList(growable: false),
      ),
    );
    if (result == null || !mounted) return;

    final template = RoutingTemplate(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: result.templateName,
      apps: result.includeApp ? [widget.app.packageName] : const [],
      domains: _selectedHosts.toList()..sort(),
      targets: result.targets,
    );

    if (result.existingModuleId == null) {
      final config = OverrideConfig(routingTemplates: [template]);
      final created = await store.add(
        name: result.templateName,
        content: config.toYaml(),
      );
      if (result.mountToCurrentProfile) {
        final profileStore = await ProfileStore.instance();
        final currentId = ref.read(currentProfileIdProvider);
        final profiles = await profileStore.list();
        for (final profile in profiles) {
          if (profile.id == currentId &&
              !profile.overrideIds.contains(created.id)) {
            await profileStore.setOverrideIds(
              profile,
              [...profile.overrideIds, created.id],
            );
            break;
          }
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已新建覆写「${created.name}」并写入 ${_selectedHosts.length} 条域名规则',
          ),
        ),
      );
    } else {
      final targetModule = store.byId(result.existingModuleId!);
      if (targetModule == null) return;
      OverrideConfig existingConfig;
      try {
        existingConfig = OverrideConfig.fromYaml(targetModule.content);
      } catch (_) {
        existingConfig = const OverrideConfig();
      }
      final updatedConfig = existingConfig.copyWith(
        routingTemplates: [...existingConfig.routingTemplates, template],
      );
      await store.update(targetModule.copyWith(content: updatedConfig.toYaml()));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已合并到覆写「${targetModule.name}」的自定义分流模板，重新连接后生效',
          ),
        ),
      );
    }
  }

  String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

  void _toggleHost(String host) {
    setState(() {
      if (!_selectedHosts.remove(host)) {
        _selectedHosts.add(host);
      }
    });
  }

  void _toggleSelectAll(List<_DomainAggregate> domains, bool allSelected) {
    setState(() {
      if (allSelected) {
        for (final d in domains) {
          _selectedHosts.remove(d.host);
        }
      } else {
        _selectedHosts.addAll(domains.map((d) => d.host));
      }
    });
  }

  void _invertSelection(List<_DomainAggregate> domains) {
    setState(() {
      for (final d in domains) {
        if (!_selectedHosts.remove(d.host)) {
          _selectedHosts.add(d.host);
        }
      }
    });
  }

  ({int all, int direct, int proxy, int reject}) _filterCounts() {
    var direct = 0;
    var proxy = 0;
    var reject = 0;
    for (final d in _domains.values) {
      if (d.isReject) {
        reject++;
      } else if (d.isDirect) {
        direct++;
      } else {
        proxy++;
      }
    }
    return (
      all: _domains.length,
      direct: direct,
      proxy: proxy,
      reject: reject,
    );
  }

  Widget _chainBadge(ThemeData theme, _DomainAggregate item) {
    final (label, color) = item.isReject
        ? ('拒绝', theme.colorScheme.error)
        : item.isDirect
            ? ('直连', Colors.teal)
            : ('代理', theme.colorScheme.primary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _emptyProcessHint(ThemeData theme) {
    if (!_sawAnyWithoutProcess || _domains.isNotEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '暂未捕获到该应用的进程连接；若刚更新配置，重连即可启用进程识别。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final profiles = await ref.read(profilesProvider.future);
                if (profiles.isEmpty) return;
                final id = await CurrentProfileController.readPersistedId();
                final target = profiles.firstWhere(
                  (p) => p.id == id,
                  orElse: () => profiles.first,
                );
                final core = ref.read(coreControllerProvider.notifier);
                await core.disconnect();
                await core.connect(target);
              },
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('重连并启用'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideTableBody(
    ThemeData theme,
    List<_DomainAggregate> domains,
    List<_RawLogRecord> logs,
    bool allSelected,
  ) {
    final counts = _filterCounts();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 240,
                      child: SegmentedButton<_MonitorView>(
                        segments: [
                          ButtonSegment(
                            value: _MonitorView.uniqueDomains,
                            label: Text('去重 (${_domains.length})', maxLines: 1),
                          ),
                          ButtonSegment(
                            value: _MonitorView.rawLogs,
                            label: Text('日志 (${_rawLogs.length})', maxLines: 1),
                          ),
                        ],
                        showSelectedIcon: false,
                        selected: {_view},
                        onSelectionChanged: (v) =>
                            setState(() => _view = v.first),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '筛选域名 / 链路 / 规则',
                          prefixIcon: Icon(Icons.search, size: 18),
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    if (_view == _MonitorView.uniqueDomains) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: domains.isEmpty
                            ? null
                            : () => _toggleSelectAll(domains, allSelected),
                        child: Text(allSelected ? '取消全选' : '全选'),
                      ),
                      TextButton(
                        onPressed: domains.isEmpty
                            ? null
                            : () => _invertSelection(domains),
                        child: const Text('反选'),
                      ),
                    ],
                  ],
                ),
              ),
              _emptyProcessHint(theme),
              if (_view == _MonitorView.uniqueDomains) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow,
                    border: Border(
                      top: BorderSide(color: theme.colorScheme.outlineVariant),
                      bottom: BorderSide(color: theme.colorScheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(width: 36),
                      Expanded(
                        flex: 4,
                        child: Text('域名 / 目标',
                            style: theme.textTheme.labelSmall),
                      ),
                      SizedBox(
                        width: 56,
                        child: Text('协议', style: theme.textTheme.labelSmall),
                      ),
                      SizedBox(
                        width: 54,
                        child: Text('次数', style: theme.textTheme.labelSmall),
                      ),
                      Expanded(
                        flex: 3,
                        child:
                            Text('规则 → 链路', style: theme.textTheme.labelSmall),
                      ),
                      SizedBox(
                        width: 112,
                        child: Text(
                          '流量',
                          textAlign: TextAlign.end,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: domains.isEmpty
                      ? Center(
                          child: Text(
                            '正在监听 ${widget.app.label} 的网络请求…',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: domains.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.5),
                          ),
                          itemBuilder: (context, index) {
                            final item = domains[index];
                            final checked = _selectedHosts.contains(item.host);
                            return InkWell(
                              onTap: () => _toggleHost(item.host),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 36,
                                      child: Checkbox(
                                        value: checked,
                                        onChanged: (_) =>
                                            _toggleHost(item.host),
                                      ),
                                    ),
                                    Expanded(
                                      flex: 4,
                                      child: Row(
                                        children: [
                                          _chainBadge(theme, item),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              item.host,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodyMedium,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(
                                      width: 56,
                                      child: Text(
                                        item.lastNetwork,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                    SizedBox(
                                      width: 54,
                                      child: Text(
                                        '${item.hitCount}',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    Expanded(
                                      flex: 3,
                                      child: Text(
                                        '${item.lastRule} → ${item.lastChain.isEmpty ? '-' : item.lastChain}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                          color: theme
                                              .colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 112,
                                      child: Text(
                                        '↑${TrafficInfo.formatBytes(item.upload)} ↓${TrafficInfo.formatBytes(item.download)}',
                                        textAlign: TextAlign.end,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ] else ...[
                Expanded(
                  child: logs.isEmpty
                      ? Center(
                          child: Text(
                            '暂无实时请求日志',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          itemCount: logs.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.5),
                          ),
                          itemBuilder: (context, index) {
                            final rec = logs[index];
                            final selected = _selectedHosts.contains(rec.host);
                            return InkWell(
                              onTap: () => _toggleHost(rec.host),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 7,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 72,
                                      child: Text(
                                        _formatTime(rec.seenAt),
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                    SizedBox(
                                      width: 52,
                                      child: Text(
                                        rec.network,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                    ),
                                    Expanded(
                                      flex: 4,
                                      child: Text(
                                        rec.host,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Expanded(
                                      flex: 3,
                                      child: Text(
                                        '${rec.rule} → ${rec.chain.isEmpty ? '-' : rec.chain}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                          color: theme
                                              .colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      selected
                                          ? Icons.check_circle
                                          : Icons.add_circle_outline,
                                      size: 18,
                                      color: selected
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ],
          ),
        ),
        VerticalDivider(
          width: 1,
          color: theme.colorScheme.outlineVariant,
        ),
        SizedBox(
          width: 300,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('快速筛选', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (filter, label, count) in [
                      (_ChainFilter.all, '全部', counts.all),
                      (_ChainFilter.direct, '直连', counts.direct),
                      (_ChainFilter.proxy, '代理', counts.proxy),
                      (_ChainFilter.reject, '拒绝', counts.reject),
                    ])
                      FilterChip(
                        label: Text('$label $count'),
                        selected: _chainFilter == filter,
                        onSelected: (_) => setState(() {
                          _chainFilter = filter;
                          _view = _MonitorView.uniqueDomains;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(
                      '已选域名 (${_selectedHosts.length})',
                      style: theme.textTheme.titleSmall,
                    ),
                    const Spacer(),
                    if (_selectedHosts.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(_selectedHosts.clear),
                        child: const Text('清空'),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: _selectedHosts.isEmpty
                      ? Center(
                          child: Text(
                            '勾选左侧域名后\n可一键导出为覆写模板',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView(
                          children: [
                            for (final host in (_selectedHosts.toList()..sort()))
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.close, size: 16),
                                  onPressed: () =>
                                      setState(() => _selectedHosts.remove(host)),
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _selectedHosts.isEmpty ? null : _exportToOverride,
                    icon: const Icon(Icons.rule_folder_outlined, size: 18),
                    label: Text(
                      _selectedHosts.isEmpty
                          ? '请先选择域名'
                          : '导出 ${_selectedHosts.length} 条为覆写模板',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactBody(
    ThemeData theme,
    List<_DomainAggregate> domains,
    List<_RawLogRecord> logs,
    bool allSelected, {
    required bool isPhone,
  }) {
    final counts = _filterCounts();
    return Column(
      children: [
        Padding(
          padding: AppLayout.pagePadding(context, top: 8, bottom: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isPhone) ...[
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<_MonitorView>(
                    segments: [
                      ButtonSegment(
                        value: _MonitorView.uniqueDomains,
                        label: Text('域名 (${_domains.length})', maxLines: 1),
                      ),
                      ButtonSegment(
                        value: _MonitorView.rawLogs,
                        label: Text('日志 (${_rawLogs.length})', maxLines: 1),
                      ),
                    ],
                    showSelectedIcon: false,
                    selected: {_view},
                    onSelectionChanged: (v) => setState(() => _view = v.first),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: '筛选域名或规则',
                    prefixIcon: Icon(Icons.search, size: 18),
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else
                Row(
                  children: [
                    SizedBox(
                      width: 220,
                      child: SegmentedButton<_MonitorView>(
                        segments: [
                          ButtonSegment(
                            value: _MonitorView.uniqueDomains,
                            label: Text('域名 (${_domains.length})', maxLines: 1),
                          ),
                          ButtonSegment(
                            value: _MonitorView.rawLogs,
                            label: Text('日志 (${_rawLogs.length})', maxLines: 1),
                          ),
                        ],
                        showSelectedIcon: false,
                        selected: {_view},
                        onSelectionChanged: (v) =>
                            setState(() => _view = v.first),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: '筛选域名 / 链路 / 规则',
                          prefixIcon: Icon(Icons.search, size: 18),
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
              if (_view == _MonitorView.uniqueDomains) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final (filter, label, count) in [
                              (_ChainFilter.all, '全部', counts.all),
                              (_ChainFilter.direct, '直连', counts.direct),
                              (_ChainFilter.proxy, '代理', counts.proxy),
                              (_ChainFilter.reject, '拒绝', counts.reject),
                            ]) ...[
                              FilterChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  isPhone ? label : '$label $count',
                                ),
                                selected: _chainFilter == filter,
                                onSelected: (_) =>
                                    setState(() => _chainFilter = filter),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                    ),
                    NierMenuButton<String>(
                      tooltip: '批量选择',
                      menuWidth: 160,
                      icon: const Icon(Icons.checklist, size: 20),
                      onSelected: (action) {
                        if (action == 'all') {
                          _toggleSelectAll(domains, allSelected);
                        } else if (action == 'invert') {
                          _invertSelection(domains);
                        } else if (action == 'clear') {
                          setState(_selectedHosts.clear);
                        }
                      },
                      items: [
                        NierMenuItem(
                          value: 'all',
                          label: allSelected ? '取消全选' : '全选当前',
                          icon: allSelected
                              ? Icons.deselect_rounded
                              : Icons.select_all_rounded,
                          enabled: domains.isNotEmpty,
                        ),
                        NierMenuItem(
                          value: 'invert',
                          label: '反选当前',
                          icon: Icons.flip_rounded,
                          enabled: domains.isNotEmpty,
                        ),
                        NierMenuItem(
                          value: 'clear',
                          label: '清空已选',
                          icon: Icons.clear_all_rounded,
                          enabled: _selectedHosts.isNotEmpty,
                          destructive: true,
                          dividerBefore: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        _emptyProcessHint(theme),
        Expanded(
          child: _view == _MonitorView.uniqueDomains
              ? (domains.isEmpty
                  ? Center(
                      child: Text(
                        '正在监听 ${widget.app.label}…',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: domains.length,
                      itemBuilder: (context, index) {
                        final item = domains[index];
                        final checked = _selectedHosts.contains(item.host);
                        final subtitle = isPhone
                            ? '${item.lastNetwork} · ${item.hitCount}次 · ${item.lastChain.isEmpty ? '-' : item.lastChain}'
                            : '${item.lastNetwork} · ${item.hitCount}次 · ${item.lastRule} → ${item.lastChain.isEmpty ? '-' : item.lastChain} · ↓${TrafficInfo.formatBytes(item.download)}';
                        return CheckboxListTile(
                          dense: true,
                          value: checked,
                          onChanged: (_) => _toggleHost(item.host),
                          title: Row(
                            children: [
                              _chainBadge(theme, item),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  item.host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      },
                    ))
              : (logs.isEmpty
                  ? Center(
                      child: Text(
                        '暂无实时请求日志',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: logs.length,
                      itemBuilder: (context, index) {
                        final rec = logs[index];
                        final selected = _selectedHosts.contains(rec.host);
                        return ListTile(
                          dense: true,
                          title: Text(
                            rec.host,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${_formatTime(rec.seenAt)} · ${rec.network} · ${rec.chain.isEmpty ? '-' : rec.chain}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Icon(
                            selected
                                ? Icons.check_circle
                                : Icons.add_circle_outline,
                            size: 20,
                            color: selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          onTap: () => _toggleHost(rec.host),
                        );
                      },
                    )),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final domains = _filteredDomains;
    final logs = _filteredLogs;
    final allSelected =
        domains.isNotEmpty && domains.every((d) => _selectedHosts.contains(d.host));
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 840;
    final isPhone = width < 560;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.app.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (!isPhone)
              Text(
                widget.app.packageName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _paused ? '继续监控' : '暂停监控',
            onPressed: () => setState(() => _paused = !_paused),
            icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
          ),
          IconButton(
            tooltip: '清空记录',
            onPressed: _clear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: isWide
          ? _buildWideTableBody(theme, domains, logs, allSelected)
          : _buildCompactBody(
              theme,
              domains,
              logs,
              allSelected,
              isPhone: isPhone,
            ),
      bottomNavigationBar: isWide || _selectedHosts.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: _exportToOverride,
                  icon: const Icon(Icons.rule_folder_outlined),
                  label: Text('导出所选 ${_selectedHosts.length} 条为覆写模板'),
                ),
              ),
            ),
    );
  }
}

class _ExportResult {
  const _ExportResult({
    required this.templateName,
    required this.targets,
    required this.existingModuleId,
    required this.mountToCurrentProfile,
    required this.includeApp,
  });

  final String templateName;
  final List<String> targets;
  final String? existingModuleId;
  final bool mountToCurrentProfile;
  final bool includeApp;
}

class _ExportOverrideDialog extends StatefulWidget {
  const _ExportOverrideDialog({
    required this.defaultName,
    required this.selectedDomainsCount,
    required this.modules,
    required this.targets,
  });

  final String defaultName;
  final int selectedDomainsCount;
  final List<OverrideModule> modules;
  final List<String> targets;

  @override
  State<_ExportOverrideDialog> createState() => _ExportOverrideDialogState();
}

class _ExportOverrideDialogState extends State<_ExportOverrideDialog> {
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.defaultName);
  late final Set<String> _chosenTargets = {
    widget.targets.contains('DIRECT') ? 'DIRECT' : widget.targets.first,
  };
  bool _mergeIntoExisting = false;
  String? _selectedModuleId;
  bool _mountToCurrent = true;
  bool _includeApp = false;

  @override
  void initState() {
    super.initState();
    if (widget.modules.isNotEmpty) {
      _selectedModuleId = widget.modules.first.id;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canMerge = widget.modules.isNotEmpty;
    return AlertDialog(
      title: Text('导出 ${widget.selectedDomainsCount} 条域名为分流模板'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '模板 / 覆写名称',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Text('目标动作（可多选，多选时自动建组）',
                  style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final target in widget.targets)
                    FilterChip(
                      label: Text(target),
                      selected: _chosenTargets.contains(target),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _chosenTargets.add(target);
                        } else if (_chosenTargets.length > 1) {
                          _chosenTargets.remove(target);
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _includeApp,
                onChanged: (v) => setState(() => _includeApp = v ?? false),
                title: const Text('同时包含该应用本身（PROCESS 规则）'),
              ),
              const Divider(),
              SegmentedButton<bool>(
                segments: [
                  const ButtonSegment(value: false, label: Text('新建覆写')),
                  ButtonSegment(
                    value: true,
                    enabled: canMerge,
                    label: const Text('合并入已有'),
                  ),
                ],
                showSelectedIcon: false,
                selected: {_mergeIntoExisting && canMerge},
                onSelectionChanged: (v) =>
                    setState(() => _mergeIntoExisting = v.first),
              ),
              const SizedBox(height: 10),
              if (!_mergeIntoExisting || !canMerge)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _mountToCurrent,
                  onChanged: (v) => setState(() => _mountToCurrent = v ?? true),
                  title: const Text('自动挂载到当前订阅'),
                )
              else
                NierSelect<String>(
                  labelText: '选择目标覆写模块',
                  value: _selectedModuleId ?? widget.modules.first.id,
                  items: [
                    for (final m in widget.modules)
                      NierSelectItem(value: m.id, label: m.name),
                  ],
                  onChanged: (v) => setState(() => _selectedModuleId = v),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim().isEmpty
                ? widget.defaultName
                : _nameCtrl.text.trim();
            Navigator.of(context).pop(
              _ExportResult(
                templateName: name,
                targets: _chosenTargets.toList(growable: false),
                existingModuleId:
                    (_mergeIntoExisting && canMerge) ? _selectedModuleId : null,
                mountToCurrentProfile: _mountToCurrent,
                includeApp: _includeApp,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
