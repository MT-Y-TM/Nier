import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/external_resources.dart';
import '../../ui/app_layout.dart';

class ExternalResourcesPage extends ConsumerStatefulWidget {
  const ExternalResourcesPage({super.key});

  @override
  ConsumerState<ExternalResourcesPage> createState() =>
      _ExternalResourcesPageState();
}

class _ExternalResourcesPageState extends ConsumerState<ExternalResourcesPage> {
  List<ExternalResourceStatus>? _statuses;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await ExternalResourceService.listStatuses();
    if (mounted) setState(() => _statuses = value);
  }

  Future<void> _update(ExternalResource resource) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ExternalResourceService.update(resource);
      await _load();
      if (mounted) _snack('${resource.label} 更新成功');
    } catch (error) {
      if (mounted) _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      for (final resource in ExternalResourceService.resources) {
        await ExternalResourceService.update(resource);
      }
      await _load();
      if (mounted) _snack('外部资源已更新');
    } catch (error) {
      await _load();
      if (mounted) _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(ExternalResource resource) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ExternalResourceService.restoreBundled(resource);
      await _load();
      if (mounted) _snack('${resource.label} 已恢复为内置版本');
    } catch (error) {
      if (mounted) _snack('$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statuses = _statuses;
    return Scaffold(
      appBar: AppBar(
        title: const Text('外部资源'),
        actions: [
          IconButton(
            onPressed: _busy ? null : _updateAll,
            tooltip: '更新全部',
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
          ),
        ],
      ),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.folder_copy_outlined,
                          color: theme.colorScheme.primary),
                      const SizedBox(width: 12),
                      Text('Geo 数据管理', style: theme.textTheme.titleSmall),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '应用默认使用内置数据。更新后的文件保存在 data/resources，'
                    '重新连接后由内核加载。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (!Platform.isWindows) ...[
                    const SizedBox(height: 8),
                    Text(
                      '当前平台的内核资源由安装包/内核自身提供；此页面主要用于 Windows 绿色版。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (statuses == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            for (final status in statuses) ...[
              _ResourceCard(
                status: status,
                busy: _busy,
                onUpdate: () => _update(status.resource),
                onRestore: () => _restore(status.resource),
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _ResourceCard extends StatelessWidget {
  const _ResourceCard({
    required this.status,
    required this.busy,
    required this.onUpdate,
    required this.onRestore,
  });

  final ExternalResourceStatus status;
  final bool busy;
  final VoidCallback onUpdate;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final source = switch (status.effectiveSource) {
      'external' => '已更新',
      'bundled' => '内置',
      _ => '缺失',
    };
    final size = status.hasExternal
        ? ExternalResourceService.formatBytes(status.externalSize)
        : (status.hasBundled ? '来自内置' : '不存在');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Icon(
              status.resource.isGeoData ? Icons.public : Icons.description_outlined,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          status.resource.label,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      Chip(
                        label: Text(source, style: theme.textTheme.labelSmall),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${status.resource.fileName} · $size',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status.resource.description,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              enabled: !busy,
              onSelected: (value) {
                if (value == 'update') onUpdate();
                if (value == 'restore') onRestore();
              },
              itemBuilder: (context) => [
                const PopupMenuItem(value: 'update', child: Text('更新此资源')),
                if (status.hasExternal)
                  const PopupMenuItem(value: 'restore', child: Text('恢复内置版本')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
