import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/effective_node.dart';
import '../../core/models.dart';
import '../../providers.dart';
import 'proxies_providers.dart';

/// 代理页：按当前模式展示分组、查看/切换节点、测延迟。
///
/// 节点选择逻辑（与 mihomo 一致）：
/// - 全局模式：所有流量走 `GLOBAL` 分组，切换 GLOBAL 的节点即可；
/// - 规则模式：流量由规则决定，每条规则指向某个分组，最终的 `MATCH` 规则是兜底；
///   需要到对应分组（默认规则分组）里切换节点，切换 `GLOBAL` 不会影响规则模式；
/// - 直连模式：不经过任何节点。
class ProxiesPage extends ConsumerWidget {
  const ProxiesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(coreControllerProvider.select((s) => s.status));
    final proxiesAsync = ref.watch(proxiesProvider);
    final mode = status.mode;
    final matchTarget = ref.watch(matchTargetGroupProvider);
    final effective = ref.watch(effectiveNodeProvider);
    final theme = Theme.of(context);

    if (status.state != CoreState.running) {
      return _EmptyHint(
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
            return _EmptyHint(
              icon: Icons.inbox_outlined,
              title: '没有可用代理组',
              description: '当前配置不包含 proxy-groups',
            );
          }
          final ordered = _orderGroups(groups, mode, matchTarget);
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            children: [
              Row(
                children: [
                  Text('代理组', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () async {
                      await ref.read(bridgeProvider).healthCheck();
                      ref.invalidate(proxiesProvider);
                    },
                    icon: const Icon(Icons.speed, size: 18),
                    label: const Text('测延迟'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _ModeHint(mode: mode, matchTarget: matchTarget, effective: effective),
              const SizedBox(height: 14),
              for (final group in ordered) ...[
                _GroupCard(
                  key: ValueKey(group.name),
                  group: group,
                  mode: mode,
                  matchTarget: matchTarget,
                ),
                const SizedBox(height: 14),
              ],
            ],
          );
        },
      ),
    );
  }

  /// 全局模式把 GLOBAL 放在最前；规则模式把默认（MATCH）分组放在最前，
  /// 并把 GLOBAL 放到最后（仅全局模式生效），方便快速找到真正需要操作的分组。
  static List<ProxyGroup> _orderGroups(List<ProxyGroup> groups, ProxyMode mode, String? matchTarget) {
    final global = groups.where((g) => g.name.toUpperCase() == 'GLOBAL').toList();
    final others = groups.where((g) => g.name.toUpperCase() != 'GLOBAL').toList();
    if (mode == ProxyMode.global) {
      return [...global, ...others];
    }
    final target = <ProxyGroup>[];
    final rest = <ProxyGroup>[];
    for (final group in others) {
      if (matchTarget != null && group.name == matchTarget) {
        target.add(group);
      } else {
        rest.add(group);
      }
    }
    return [...target, ...rest, ...global];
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

    String title;
    String body;
    IconData icon;
    switch (mode) {
      case ProxyMode.global:
        icon = Icons.public;
        title = '全局模式';
        body = '所有流量都使用 GLOBAL 分组的当前节点。'
            '${effective != null ? "当前出口：${effective!.leaf}" : ""}';
        break;
      case ProxyMode.rule:
        icon = Icons.rule;
        title = '规则模式';
        body = matchTarget == null
            ? '流量按规则分流，请在规则指向的分组内选择节点；GLOBAL 分组仅在全局模式生效。'
            : '流量按规则分流，默认（最终 MATCH）分组为「$matchTarget」，'
                '请在该分组内选择节点；切换 GLOBAL 不会影响规则模式。';
        break;
      case ProxyMode.direct:
        icon = Icons.arrow_forward;
        title = '直连模式';
        body = '所有流量直接连接目标地址，不经过代理节点。';
        break;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupCard extends ConsumerStatefulWidget {
  const _GroupCard({super.key, required this.group, required this.mode, required this.matchTarget});

  final ProxyGroup group;
  final ProxyMode mode;
  final String? matchTarget;

  @override
  ConsumerState<_GroupCard> createState() => _GroupCardState();
}

class _GroupCardState extends ConsumerState<_GroupCard> {
  bool _expanded = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _expanded = _isRelevant(widget.mode, widget.matchTarget, widget.group.name);
  }

  @override
  void didUpdateWidget(covariant _GroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasRelevant = _isRelevant(oldWidget.mode, oldWidget.matchTarget, oldWidget.group.name);
    final isRelevantNow = _isRelevant(widget.mode, widget.matchTarget, widget.group.name);
    if (!wasRelevant && isRelevantNow) {
      setState(() => _expanded = true);
    } else if (wasRelevant && !isRelevantNow) {
      setState(() => _expanded = false);
    }
  }

  /// 规则模式下默认展开 MATCH 目标分组；全局模式下默认展开 GLOBAL。
  static bool _isRelevant(ProxyMode mode, String? matchTarget, String name) {
    final isGlobal = name.toUpperCase() == 'GLOBAL';
    if (isGlobal) return mode == ProxyMode.global;
    return matchTarget != null && name == matchTarget;
  }

  bool get _isGlobal => widget.group.name.toUpperCase() == 'GLOBAL';

  /// mihomo 中只有 Selector 分组支持手动指定节点；URLTest/Fallback 等是自动策略。
  bool get _selectable => widget.group.type.toLowerCase() == 'selector';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final group = widget.group;
    final isMatchTarget = widget.matchTarget != null && group.name == widget.matchTarget;
    final globalInactive = _isGlobal && widget.mode != ProxyMode.global;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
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
                          '${group.type} · ${group.now.isEmpty ? "未选择" : group.now}',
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
                            try {
                              await ref.read(bridgeProvider).healthCheck(group: group.name);
                              ref.invalidate(proxiesProvider);
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: _busy
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.speed, size: 20),
                  ),
                  Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
            if (globalInactive) ...[
              const SizedBox(height: 6),
              Text(
                '当前为规则模式，GLOBAL 的切换只在全局模式生效。',
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.outline),
              ),
            ],
            if (_expanded) ...[
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 6),
              if (!_selectable && !_isGlobal)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '该分组由内核按延迟/可用性自动选择，不能手动指定；如需固定节点，请在上层 Selector 分组中选择，或使用覆写把规则改到 Selector 分组。',
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              for (final node in group.proxies)
                _NodeTile(
                  node: node,
                  selected: node.name == group.now,
                  selectable: _selectable,
                  onTap: () => _onNodeTap(node),
                ),
            ],
          ],
        ),
      ),
    );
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
    ref.invalidate(proxiesProvider);
    if (_isGlobal && widget.mode != ProxyMode.global) {
      _snack('已切换 GLOBAL 节点，将在全局模式下生效');
    } else if (_isGlobal && widget.mode == ProxyMode.global) {
      _snack('已切换全局节点：${node.name}');
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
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
    final delayColor = node.delay <= 0 || node.delay >= 65535
        ? scheme.onSurfaceVariant
        : node.delay < 200
            ? Colors.greenAccent
            : node.delay < 500
                ? Colors.amberAccent
                : Colors.redAccent;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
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
            const SizedBox(width: 12),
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
            const SizedBox(width: 10),
            Text(
              node.isGroup
                  ? '组'
                  : node.delay >= 65535
                      ? '超时'
                      : node.delay > 0
                          ? '${node.delay}ms'
                          : '—',
              style: theme.textTheme.labelSmall?.copyWith(color: delayColor),
            ),
          ],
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
