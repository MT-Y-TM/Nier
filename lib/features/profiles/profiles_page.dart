import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../services/profile_store.dart';
import '../overrides/override_editor_page.dart';
import 'import_sheet.dart';

/// 配置管理页：导入、切换、查看与删除配置。
class ProfilesPage extends ConsumerWidget {
  const ProfilesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profilesAsync = ref.watch(profilesProvider);
    final currentId = ref.watch(currentProfileIdProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('配置管理'),
        actions: [
          IconButton(
            onPressed: () => showImportSheet(context, ref),
            icon: const Icon(Icons.add),
            tooltip: '导入配置',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(profilesProvider),
        child: profilesAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(child: Text('读取配置失败: $error')),
          data: (profiles) {
            if (profiles.isEmpty) {
              return ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 80),
                  Icon(Icons.folder_off_outlined, size: 64, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(height: 16),
                  Text('还没有配置', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Text(
                    '可以导入订阅链接、粘贴 YAML 或创建直连测试配置',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () => showImportSheet(context, ref),
                    icon: const Icon(Icons.add),
                    label: const Text('导入配置'),
                  ),
                ],
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: profiles.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final profile = profiles[index];
                return _ProfileTile(
                  profile: profile,
                  selected: profile.id == currentId,
                  onUse: () async {
                    await ref.read(currentProfileIdProvider.notifier).select(profile.id);
                    final status = ref.read(coreControllerProvider).status;
                    if (status.state == CoreState.running) {
                      await ref.read(coreControllerProvider.notifier).reloadConfig(profile);
                    }
                  },
                  onDelete: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('删除配置'),
                        content: Text('确定删除「${profile.name}」吗？该操作不可恢复。'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
                        ],
                      ),
                    );
                    if (confirmed != true) return;
                    final store = await ProfileStore.instance();
                    await store.delete(profile);
                    if (currentId == profile.id) {
                      await ref.read(currentProfileIdProvider.notifier).select(null);
                    }
                    ref.invalidate(profilesProvider);
                  },
                  onView: () => _showConfigDialog(context, profile),
                  onOverride: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => OverrideEditorPage(profile: profile),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _showConfigDialog(BuildContext context, Profile profile) async {
    final content = await _read(profile.originalPath);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(profile.name),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              content,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭')),
        ],
      ),
    );
  }

  Future<String> _read(String path) async {
    try {
      return await io.File(path).readAsString();
    } catch (e) {
      return '读取失败: $e';
    }
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.selected,
    required this.onUse,
    required this.onDelete,
    required this.onView,
    required this.onOverride,
  });

  final Profile profile;
  final bool selected;
  final VoidCallback onUse;
  final VoidCallback onDelete;
  final VoidCallback onView;
  final VoidCallback onOverride;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle : Icons.circle_outlined,
              color: selected ? scheme.primary : scheme.outline,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile.name,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_typeLabel(profile.type)} · ${_formatTime(profile.updatedAt)}',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            IconButton(onPressed: onUse, icon: const Icon(Icons.play_arrow), tooltip: '使用'),
            IconButton(onPressed: onOverride, icon: const Icon(Icons.tune), tooltip: '配置覆写'),
            IconButton(onPressed: onView, icon: const Icon(Icons.description_outlined), tooltip: '查看配置'),
            IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline), tooltip: '删除'),
          ],
        ),
      ),
    );
  }

  static String _typeLabel(String type) {
    switch (type) {
      case 'url':
        return '订阅';
      case 'builtin':
        return '内置';
      case 'manual':
        return '本地';
      default:
        return type;
    }
  }

  static String _formatTime(DateTime time) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }
}
