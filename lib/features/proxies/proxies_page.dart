import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import 'proxies_providers.dart';

/// 代理页：查看代理组与节点、切换节点、测延迟。
class ProxiesPage extends ConsumerWidget {
  const ProxiesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(coreControllerProvider.select((s) => s.status));
    final proxiesAsync = ref.watch(proxiesProvider);
    final theme = Theme.of(context);

    if (status.state != CoreState.running) {
      return _EmptyHint(
        icon: Icons.swap_vert,
        title: '未连接',
        description: '连接 VPN 后可以查看代理组并切换节点',
      );
    }

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(proxiesProvider),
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
              for (final group in groups) ...[
                _GroupCard(group: group),
                const SizedBox(height: 14),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _GroupCard extends ConsumerStatefulWidget {
  const _GroupCard({required this.group});

  final ProxyGroup group;

  @override
  ConsumerState<_GroupCard> createState() => _GroupCardState();
}

class _GroupCardState extends ConsumerState<_GroupCard> {
  bool _expanded = true;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final group = widget.group;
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
                        Text(
                          group.name,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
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
            if (_expanded) ...[
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 6),
              for (final node in group.proxies)
                _NodeTile(
                  node: node,
                  selected: node.name == group.now,
                  onTap: () async {
                    final ok = await ref.read(bridgeProvider).selectProxy(group.name, node.name);
                    if (ok) {
                      ref.invalidate(proxiesProvider);
                    }
                  },
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NodeTile extends StatelessWidget {
  const _NodeTile({required this.node, required this.selected, required this.onTap});

  final ProxyNode node;
  final bool selected;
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
              selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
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
