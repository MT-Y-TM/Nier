import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/effective_node.dart';
import '../../core/models.dart';
import '../../providers.dart';
import '../../services/health_check_settings.dart';
import '../../services/proxy_view_settings.dart';
import '../../services/proxy_selection_store.dart';
import '../../ui/app_layout.dart';
import 'proxies_providers.dart';

/// 代理页：按当前模式展示分组、查看/切换节点、测延迟。
///
/// 节点选择逻辑（与 mihomo 一致）：
/// - 全局模式：所有流量走 `GLOBAL` 分组；
/// - 规则模式：流量由规则决定，最后一条 `MATCH` 规则指向的分组是默认出口；
/// - 直连模式：不经过任何节点。
class ProxiesPage extends ConsumerStatefulWidget {
  const ProxiesPage({super.key});

  @override
  ConsumerState<ProxiesPage> createState() => _ProxiesPageState();
}

class _ProxiesPageState extends ConsumerState<ProxiesPage> {
  bool _selectionRestoreStarted = false;
  bool _testingAll = false;
  Timer? _healthPollTimer;
  bool _initialRefreshStarted = false;

  int get _healthConcurrency =>
      ref.read(concurrentHealthCheckProvider);

  @override
  void dispose() {
    _healthPollTimer?.cancel();
    super.dispose();
  }

  void _stopHealthPolling() {
    _healthPollTimer?.cancel();
    _healthPollTimer = null;
  }

  /// 连接后内核会在后台自动测速，页面打开时短时间轮询几次以显示增量结果。
  void _scheduleInitialRefresh() {
    if (_initialRefreshStarted) return;
    _initialRefreshStarted = true;
    var ticks = 0;
    Timer.periodic(const Duration(milliseconds: 500), (timer) {
      ticks++;
      if (!mounted || ticks > 12) {
        timer.cancel();
        return;
      }
      ref.invalidate(proxiesProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(coreControllerProvider.select((s) => s.status));
    final proxiesAsync = ref.watch(proxiesProvider);
    final mode = status.mode;
    final matchTarget = ref.watch(matchTargetGroupProvider);
    final effective = ref.watch(effectiveNodeProvider);
    final viewSettings = ref.watch(proxyViewSettingsProvider);
    final sort = viewSettings.sort;
    final grid = viewSettings.grid;
    final theme = Theme.of(context);

    if (status.state != CoreState.running) {
      return const _EmptyHint(
        icon: Icons.swap_vert,
        title: '未连接',
        description: '连接 VPN 后可以查看代理组并切换节点',
      );
    }

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(proxiesProvider);
        ref.invalidate(rulesProvider);
      },
      child: proxiesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _EmptyHint(
          icon: Icons.error_outline,
          title: '读取代理组失败',
          description: '$error',
        ),
        data: (groups) {
          if (groups.isEmpty) {
            return const _EmptyHint(
              icon: Icons.inbox_outlined,
              title: '没有可用代理组',
              description: '当前配置不包含 proxy-groups',
            );
          }
          _scheduleSelectionRestore(groups);
          _scheduleInitialRefresh();
          final ordered = _orderGroups(groups, mode);
          return ListView(
            padding: AppLayout.pagePadding(context, top: 12),
            children: [
              Row(
                children: [
                  Text(
                    '代理组',
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: grid ? '切换为单列' : '切换为双列',
                    onPressed: () => ref.read(proxyViewSettingsProvider.notifier).setGrid(!grid),
                    icon: Icon(grid ? Icons.view_list_outlined : Icons.grid_view_outlined),
                  ),
                  PopupMenuButton<ProxyNodeSort>(
                    tooltip: '节点排序',
                    icon: const Icon(Icons.sort),
                    initialValue: sort,
                    onSelected: (value) => ref.read(proxyViewSettingsProvider.notifier).setSort(value),
                    itemBuilder: (context) => [
                      for (final value in ProxyNodeSort.values)
                        PopupMenuItem<ProxyNodeSort>(
                          value: value,
                          child: Row(
                            children: [
                              Expanded(child: Text(value.label)),
                              if (value == sort) const Icon(Icons.check, size: 18),
                            ],
                          ),
                        ),
                    ],
                  ),
                  TextButton.icon(
                    onPressed: _testingAll
                        ? null
                        : () => _runHealthCheckAll(groups),
                    icon: _testingAll
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.speed, size: 18),
                    label: Text(_testingAll ? '测速中' : '测延迟'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _ModeHint(mode: mode, matchTarget: matchTarget, effective: effective),
              const SizedBox(height: 14),
              for (final group in ordered) ...[
                _GroupCard(
                  key: ValueKey(group.name),
                  group: group,
                  mode: mode,
                  matchTarget: matchTarget,
                  sort: sort,
                  grid: grid,
                ),
                const SizedBox(height: 12),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _runHealthCheckAll(List<ProxyGroup> initialGroups) async {
    setState(() => _testingAll = true);
    final baseline = _collectTestableDelays(initialGroups);
    final total = baseline.length;
    final completed = <String>{};
    final progress = ValueNotifier<({int done, int total})>((done: 0, total: total));
    final messenger = ScaffoldMessenger.of(context);
    if (total > 0) {
      _showHealthProgressBubble(messenger, progress);
    }

    _healthPollTimer?.cancel();
    _healthPollTimer = Timer.periodic(const Duration(milliseconds: 350), (_) async {
      if (!mounted) return;
      try {
        final latest = await ref.read(bridgeProvider).queryProxies();
        if (!mounted) return;
        _updateCompletedNodes(latest, baseline, completed);
        progress.value = (done: completed.length, total: total);
      } catch (_) {
        // 忽略单次轮询异常
      }
      if (mounted) ref.invalidate(proxiesProvider);
    });

    try {
      await ref.read(bridgeProvider).healthCheck(concurrency: _healthConcurrency);
    } finally {
      _stopHealthPolling();
      progress.dispose();
      if (mounted) {
        setState(() => _testingAll = false);
        ref.invalidate(proxiesProvider);
        if (total > 0) {
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 3),
                content: Text('节点测速完成（$total / $total）'),
              ),
            );
        }
      }
    }
  }

  /// 首次展示代理页时，把记住的分组选择再应用一次，并刷新列表，
  /// 避免连接后内核已恢复但页面仍显示旧选择。
  void _scheduleSelectionRestore(List<ProxyGroup> groups) {
    if (_selectionRestoreStarted) return;
    _selectionRestoreStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        var profileId = ref.read(currentProfileIdProvider);
        if (profileId == null) {
          final profiles = await ref.read(profilesProvider.future);
          if (profiles.isEmpty) return;
          profileId = profiles.first.id;
        }
        final store = await ProxySelectionStore.instance();
        final remembered = store.forProfile(profileId);
        if (remembered.isEmpty) return;
        var changed = false;
        for (final group in groups) {
          final expected = remembered[group.name];
          if (expected == null) continue;
          if (group.type.toLowerCase() != 'selector') continue;
          if (group.now == expected) continue;
          if (!group.proxies.any((node) => node.name == expected)) continue;
          await ref.read(bridgeProvider).selectProxy(group.name, expected);
          changed = true;
        }
        if (changed && mounted) {
          ref.invalidate(proxiesProvider);
        }
      } catch (_) {
        // 恢复失败不阻塞页面
      }
    });
  }
  /// 分组顺序固定按订阅原始顺序（GLOBAL 在规则/直连模式下放最后，全局模式下置顶）。
  /// 节点排序选项只影响分组内部的节点，不会改变分组本身的顺序。
  static List<ProxyGroup> _orderGroups(List<ProxyGroup> groups, ProxyMode mode) {
    final global = groups.where((g) => g.name.toUpperCase() == 'GLOBAL').toList();
    final others = groups.where((g) => g.name.toUpperCase() != 'GLOBAL').toList();
    others.sort((a, b) {
      final ai = a.order < 0 ? 1 << 20 : a.order;
      final bi = b.order < 0 ? 1 << 20 : b.order;
      if (ai != bi) return ai.compareTo(bi);
      return a.name.compareTo(b.name);
    });
    return mode == ProxyMode.global ? [...global, ...others] : [...others, ...global];
  }
}

class _ModeHint extends StatelessWidget {
  const _ModeHint({required this.mode, required this.matchTarget, required this.effective});

  final ProxyMode mode;
  final String? matchTarget;
  final EffectiveNode? effective;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    String label;
    IconData icon;
    switch (mode) {
      case ProxyMode.global:
        icon = Icons.public;
        label = effective != null ? '全局 · ${effective!.leaf}' : '全局模式';
        break;
      case ProxyMode.rule:
        icon = Icons.rule;
        label = matchTarget == null ? '规则模式' : '规则 · 默认 $matchTarget';
        break;
      case ProxyMode.direct:
        icon = Icons.arrow_forward;
        label = '直连模式';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupCard extends ConsumerStatefulWidget {
  const _GroupCard({
    super.key,
    required this.group,
    required this.mode,
    required this.matchTarget,
    required this.sort,
    required this.grid,
  });

  final ProxyGroup group;
  final ProxyMode mode;
  final String? matchTarget;
  final ProxyNodeSort sort;
  final bool grid;

  @override
  ConsumerState<_GroupCard> createState() => _GroupCardState();
}

class _GroupCardState extends ConsumerState<_GroupCard> {
  bool _busy = false;
  Timer? _pollTimer;
  String? _localSelected;

  String get _selectedName => _localSelected ?? widget.group.now;

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _GroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.now != widget.group.now) {
      _localSelected = null;
    }
  }

  bool get _isGlobal => widget.group.name.toUpperCase() == 'GLOBAL';

  /// mihomo 中只有 Selector 分组支持手动指定节点；URLTest/Fallback 等是自动策略。
  bool get _selectable => widget.group.type.toLowerCase() == 'selector';

  List<ProxyNode> get _sortedNodes {
    final nodes = [...widget.group.proxies];
    switch (widget.sort) {
      case ProxyNodeSort.defaultOrder:
        break;
      case ProxyNodeSort.az:
        nodes.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case ProxyNodeSort.delay:
        nodes.sort((a, b) {
          final rank = _delayRank(a.delay).compareTo(_delayRank(b.delay));
          return rank != 0 ? rank : a.name.compareTo(b.name);
        });
        break;
    }
    return nodes;
  }

  static int _delayRank(int delay) {
    if (delay <= 0 || delay >= 65535) return 1 << 30;
    return delay;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final group = widget.group;
    final isMatchTarget = widget.matchTarget != null && group.name == widget.matchTarget;
    final globalInactive = _isGlobal && widget.mode != ProxyMode.global;
    final expanded = ref.watch(proxyExpandedProvider)[group.name] ?? false;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => _toggleExpanded(!expanded),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              group.name,
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            if (isMatchTarget)
                              _Tag(text: '默认规则', color: theme.colorScheme.primary),
                            if (globalInactive) _Tag(text: '仅全局模式', color: theme.colorScheme.outline),
                            if (!_selectable && !_isGlobal)
                              _Tag(text: '自动策略', color: theme.colorScheme.tertiary),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${group.type} · ${_selectedName.isEmpty ? "未选择" : _selectedName}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '测延迟',
                    onPressed: _busy
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            final baseline = _collectTestableDelays([group]);
                            final total = baseline.length;
                            final completed = <String>{};
                            final progress = ValueNotifier<({int done, int total})>(
                              (done: 0, total: total),
                            );
                            final messenger = ScaffoldMessenger.of(context);
                            if (total > 0) {
                              _showHealthProgressBubble(messenger, progress);
                            }
                            _pollTimer?.cancel();
                            _pollTimer = Timer.periodic(
                              const Duration(milliseconds: 350),
                              (_) async {
                                if (!mounted) return;
                                try {
                                  final latest = await ref.read(bridgeProvider).queryProxies();
                                  if (!mounted) return;
                                  final matched = latest.where((g) => g.name == group.name);
                                  _updateCompletedNodes(matched, baseline, completed);
                                  progress.value = (done: completed.length, total: total);
                                } catch (_) {
                                  // 忽略单次轮询异常
                                }
                                if (mounted) ref.invalidate(proxiesProvider);
                              },
                            );
                            try {
                              await ref.read(bridgeProvider).healthCheck(
                                    group: group.name,
                                    concurrency:
                                        ref.read(concurrentHealthCheckProvider),
                                  );
                            } finally {
                              _pollTimer?.cancel();
                              _pollTimer = null;
                              progress.dispose();
                              if (mounted) {
                                setState(() => _busy = false);
                                ref.invalidate(proxiesProvider);
                                if (total > 0) {
                                  messenger
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        duration: const Duration(seconds: 3),
                                        content: Text('「${group.name}」测速完成（$total / $total）'),
                                      ),
                                    );
                                }
                              }
                            }
                          },
                    icon: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.speed, size: 20),
                  ),
                  Icon(expanded ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
            if (globalInactive) ...[
              const SizedBox(height: 4),
              Text(
                '当前为规则模式，GLOBAL 的切换只在全局模式生效。',
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.outline),
              ),
            ],
            if (expanded) ...[
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 6),
              if (!_selectable && !_isGlobal)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '该分组由内核按延迟/可用性自动选择，不能手动指定；如需固定节点，请在上层 Selector 分组中选择。',
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              if (widget.grid) _buildGrid() else _buildList(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    return Column(
      children: [
        for (final node in _sortedNodes)
          _NodeTile(
            node: node,
            selected: node.name == _selectedName,
            selectable: _selectable,
            onTap: () => _onNodeTap(node),
          ),
      ],
    );
  }

  Widget _buildGrid() {
    final nodes = _sortedNodes;
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        final width = (constraints.maxWidth - spacing) / 2;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final node in nodes)
              SizedBox(
                width: width,
                child: _GridNodeTile(
                  node: node,
                  selected: node.name == _selectedName,
                  selectable: _selectable,
                  onTap: () => _onNodeTap(node),
                ),
              ),
          ],
        );
      },
    );
  }

  void _toggleExpanded(bool value) {
    final current = Map<String, bool>.from(ref.read(proxyExpandedProvider));
    current[widget.group.name] = value;
    ref.read(proxyExpandedProvider.notifier).state = current;
  }

  Future<void> _onNodeTap(ProxyNode node) async {
    if (!_selectable) {
      _snack('「${widget.group.name}」是自动策略分组，不能手动选择节点');
      return;
    }
    final ok = await ref.read(bridgeProvider).selectProxy(widget.group.name, node.name);
    if (!mounted) return;
    if (!ok) {
      _snack('切换节点失败，请稍后重试');
      return;
    }
    var profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) {
      try {
        final profiles = await ref.read(profilesProvider.future);
        if (profiles.isNotEmpty) profileId = profiles.first.id;
      } catch (_) {}
    }
    if (profileId != null) {
      try {
        final store = await ProxySelectionStore.instance();
        await store.save(profileId, widget.group.name, node.name);
      } catch (_) {
        // 记忆失败不影响当前切换
      }
    }
    // 只更新本地选中状态，不重新拉取分组，避免节点列表在点击后重新排序。
    if (mounted) setState(() => _localSelected = node.name);
    if (_isGlobal && widget.mode != ProxyMode.global) {
      _snack('已切换 GLOBAL 节点，将在全局模式下生效');
    } else if (_isGlobal && widget.mode == ProxyMode.global) {
      _snack('已切换全局节点：${node.name}');
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

const _nonTestableNodes = {
  '',
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'COMPATIBLE',
};

/// 收集可测速的唯一真实节点及其测速前的基线延迟。
Map<String, int> _collectTestableDelays(Iterable<ProxyGroup> groups) {
  final delays = <String, int>{};
  for (final group in groups) {
    for (final node in group.proxies) {
      if (node.isGroup) continue;
      if (_nonTestableNodes.contains(node.name.toUpperCase())) continue;
      delays.putIfAbsent(node.name, () => node.delay);
    }
  }
  return delays;
}

/// 比对最新代理组快照，标记本轮已产生新测速结果的节点。
void _updateCompletedNodes(
  Iterable<ProxyGroup> groups,
  Map<String, int> baseline,
  Set<String> completed,
) {
  for (final group in groups) {
    for (final node in group.proxies) {
      final before = baseline[node.name];
      if (before == null || completed.contains(node.name)) continue;
      if ((before == 0 && node.delay > 0) || (before > 0 && node.delay != before)) {
        completed.add(node.name);
      }
    }
  }
}

/// 展示实时更新的「已检测 / 总数量」测速进度气泡。
void _showHealthProgressBubble(
  ScaffoldMessengerState messenger,
  ValueNotifier<({int done, int total})> progress,
) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(minutes: 5),
        content: ValueListenableBuilder<({int done, int total})>(
          valueListenable: progress,
          builder: (_, value, _) => Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Text('正在检测节点：${value.done} / ${value.total}'),
            ],
          ),
        ),
      ),
    );
}

String _delayLabel(ProxyNode node) {
  if (node.isGroup) return '组';
  if (node.delay >= 65535) return '超时';
  if (node.delay <= 0) return '—';
  return '${node.delay}ms';
}

Color _delayColor(ThemeData theme, ProxyNode node) {
  if (node.delay <= 0 || node.delay >= 65535) return theme.colorScheme.onSurfaceVariant;
  if (node.delay < 200) return Colors.greenAccent;
  if (node.delay < 500) return Colors.amberAccent;
  return Colors.redAccent;
}

class _NodeTile extends StatelessWidget {
  const _NodeTile({
    required this.node,
    required this.selected,
    required this.selectable,
    required this.onTap,
  });

  final ProxyNode node;
  final bool selected;
  final bool selectable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : selectable
                      ? Icons.radio_button_unchecked
                      : Icons.auto_mode,
              size: 20,
              color: selected ? scheme.primary : scheme.outline,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                node.name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              node.type,
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 8),
            Text(
              _delayLabel(node),
              style: theme.textTheme.labelSmall?.copyWith(color: _delayColor(theme, node)),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridNodeTile extends StatelessWidget {
  const _GridNodeTile({
    required this.node,
    required this.selected,
    required this.selectable,
    required this.onTap,
  });

  final ProxyNode node;
  final bool selected;
  final bool selectable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.18)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : selectable
                            ? Icons.radio_button_unchecked
                            : Icons.auto_mode,
                    size: 16,
                    color: selected ? scheme.primary : scheme.outline,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      node.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      node.type,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  Text(
                    _delayLabel(node),
                    style: theme.textTheme.labelSmall?.copyWith(color: _delayColor(theme, node)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.icon, required this.title, required this.description});

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: theme.colorScheme.onSurfaceVariant),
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
