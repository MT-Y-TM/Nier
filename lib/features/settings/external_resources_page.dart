import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers.dart';
import '../../services/external_resources.dart';
import '../../ui/app_layout.dart';
import '../../ui/nier_menu.dart';
import '../../ui/fancy_motion.dart';

class _ResourceDownloadState {
  const _ResourceDownloadState({
    required this.cancelToken,
    this.receivedBytes = 0,
    this.totalBytes = -1,
  });

  final ExternalResourceCancelToken cancelToken;
  final int receivedBytes;
  final int totalBytes;

  double? get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

class ExternalResourcesPage extends ConsumerStatefulWidget {
  const ExternalResourcesPage({super.key});

  @override
  ConsumerState<ExternalResourcesPage> createState() =>
      _ExternalResourcesPageState();
}

class _ExternalResourcesPageState extends ConsumerState<ExternalResourcesPage> {
  List<ExternalResourceStatus>? _statuses;
  final Map<String, _ResourceDownloadState> _downloads = {};
  final Set<String> _restoring = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final state in _downloads.values) {
      state.cancelToken.cancel();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final value = await ExternalResourceService.listStatuses();
    if (mounted) setState(() => _statuses = value);
  }

  Future<void> _update(ExternalResourceStatus status) async {
    final resource = status.resource;
    if (_downloads.containsKey(resource.id) || _restoring.contains(resource.id)) {
      return;
    }
    final token = ExternalResourceCancelToken();
    setState(() {
      _downloads[resource.id] = _ResourceDownloadState(cancelToken: token);
    });
    try {
      final activeProxyPort = await ref.read(bridgeProvider).proxyPort();
      await ExternalResourceService.update(
        resource,
        urlsOverride: status.activeUrls,
        proxyPort: activeProxyPort,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted || !_downloads.containsKey(resource.id)) return;
          setState(() {
            _downloads[resource.id] = _ResourceDownloadState(
              cancelToken: token,
              receivedBytes: received,
              totalBytes: total,
            );
          });
        },
      );
      await _load();
      if (mounted) _snack('${resource.label} 更新成功');
    } on ExternalResourceCancelledException catch (e) {
      if (mounted) _snack('$e');
    } catch (error) {
      if (mounted) _snack('$error');
    } finally {
      if (mounted) {
        setState(() => _downloads.remove(resource.id));
      }
    }
  }

  void _cancel(ExternalResource resource) {
    final state = _downloads[resource.id];
    if (state == null) return;
    state.cancelToken.cancel();
    setState(() => _downloads.remove(resource.id));
    _snack('已取消 ${resource.label} 下载');
  }

  Future<void> _updateAll() async {
    final statuses = _statuses;
    if (statuses == null) return;
    final pending = statuses
        .where(
          (s) =>
              !_downloads.containsKey(s.resource.id) &&
              !_restoring.contains(s.resource.id),
        )
        .toList();
    if (pending.isEmpty) return;
    await Future.wait(pending.map(_update));
  }

  Future<void> _restore(ExternalResource resource) async {
    if (_downloads.containsKey(resource.id) || _restoring.contains(resource.id)) {
      return;
    }
    setState(() => _restoring.add(resource.id));
    try {
      await ExternalResourceService.restoreBundled(resource);
      await _load();
      if (mounted) _snack('${resource.label} 已恢复为内置版本');
    } catch (error) {
      if (mounted) _snack('$error');
    } finally {
      if (mounted) setState(() => _restoring.remove(resource.id));
    }
  }

  Future<void> _editUrls(ExternalResourceStatus status) async {
    final controller = TextEditingController(
      text: status.activeUrls.join('\n'),
    );
    final saved = await showJellyDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('编辑下载来源 · ${status.resource.label}'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '每行填写一个 HTTPS 下载地址，按顺序自动回退。留空保存则恢复默认来源。',
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'https://...',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            child: const Text('恢复默认'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null) return;
    final urls = saved
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await ExternalResourceService.saveCustomUrls(status.resource.id, urls);
    await _load();
    if (mounted) {
      _snack(urls.isEmpty ? '已恢复默认下载来源' : '已保存自定义下载来源');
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
    final hasAnyDownloading = _downloads.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('外部资源'),
        actions: [
          IconButton(
            onPressed: statuses == null ? null : _updateAll,
            tooltip: hasAnyDownloading ? '并发更新其余资源' : '全部并发更新',
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          FancyReveal(
            index: 0,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.folder_copy_outlined,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 12),
                        Text('Geo 数据管理', style: theme.textTheme.titleSmall),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '应用默认使用内置数据。支持多资源并发下载、实时进度与取消；'
                      '更新后的文件保存在 data/resources，重新连接后由内核加载。',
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
          ),
          const SizedBox(height: 12),
          if (statuses == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            for (var i = 0; i < statuses.length; i++) ...[
              FancyReveal(
                index: i + 1,
                child: _ResourceCard(
                  status: statuses[i],
                  download: _downloads[statuses[i].resource.id],
                  restoring: _restoring.contains(statuses[i].resource.id),
                  onUpdate: () => _update(statuses[i]),
                  onCancel: () => _cancel(statuses[i].resource),
                  onEditUrls: () => _editUrls(statuses[i]),
                  onRestore: () => _restore(statuses[i].resource),
                ),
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
    required this.download,
    required this.restoring,
    required this.onUpdate,
    required this.onCancel,
    required this.onEditUrls,
    required this.onRestore,
  });

  final ExternalResourceStatus status;
  final _ResourceDownloadState? download;
  final bool restoring;
  final VoidCallback onUpdate;
  final VoidCallback onCancel;
  final VoidCallback onEditUrls;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final downloading = download != null;
    final source = switch (status.effectiveSource) {
      'external' => '已更新',
      'bundled' => '内置',
      _ => '缺失',
    };
    final size = status.hasExternal
        ? ExternalResourceService.formatBytes(status.externalSize)
        : (status.hasBundled ? '来自内置' : '不存在');
    final progress = download?.progress;
    final progressText = download == null
        ? null
        : download!.totalBytes > 0
            ? '${ExternalResourceService.formatBytes(download!.receivedBytes)} / '
                '${ExternalResourceService.formatBytes(download!.totalBytes)} '
                '(${((progress ?? 0) * 100).round()}%)'
            : '已下载 ${ExternalResourceService.formatBytes(download!.receivedBytes)}';

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  status.resource.isGeoData
                      ? Icons.public
                      : Icons.description_outlined,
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
                          if (status.hasCustomUrls)
                            const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: Chip(
                                label: Text('自定义源', style: TextStyle(fontSize: 11)),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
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
                if (downloading)
                  IconButton(
                    tooltip: '取消下载',
                    onPressed: onCancel,
                    icon: const Icon(Icons.close),
                  )
                else
                  IconButton(
                    tooltip: '下载 / 更新',
                    onPressed: restoring ? null : onUpdate,
                    icon: const Icon(Icons.download_outlined),
                  ),
                NierMenuButton<String>(
                  enabled: !restoring,
                  tooltip: '更多操作',
                  onSelected: (value) {
                    if (value == 'update') onUpdate();
                    if (value == 'cancel') onCancel();
                    if (value == 'edit') onEditUrls();
                    if (value == 'restore') onRestore();
                  },
                  items: [
                    if (!downloading)
                      const NierMenuItem(
                        value: 'update',
                        label: '更新此资源',
                        icon: Icons.refresh_rounded,
                      )
                    else
                      const NierMenuItem(
                        value: 'cancel',
                        label: '取消下载',
                        icon: Icons.close_rounded,
                        destructive: true,
                      ),
                    const NierMenuItem(
                      value: 'edit',
                      label: '编辑下载来源',
                      icon: Icons.link_rounded,
                    ),
                    if (status.hasExternal && !downloading)
                      const NierMenuItem(
                        value: 'restore',
                        label: '恢复内置版本',
                        icon: Icons.restore_rounded,
                        dividerBefore: true,
                      ),
                  ],
                ),
              ],
            ),
            if (downloading) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 4),
                    Text(
                      progressText ?? '正在连接…',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
