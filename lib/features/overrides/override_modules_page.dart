import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/override_module.dart';
import '../../providers.dart';
import '../../theme_system/theme_system.dart';
import '../../services/override_store.dart';
import '../../services/profile_store.dart';
import '../../services/runtime_actions.dart';
import '../../ui/app_layout.dart';
import '../../ui/nier_menu.dart';
import '../../ui/fancy_motion.dart';
import 'override_module_editor_page.dart';
import 'override_providers.dart';

/// 覆写（顶级模块）：管理可挂载、可排序的配置覆写模块。
class OverrideModulesPage extends ConsumerWidget {
  const OverrideModulesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final modulesAsync = ref.watch(overrideModulesProvider);
    final profilesAsync = ref.watch(profilesProvider);

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              AppLayout.horizontalInset(context),
              16,
              AppLayout.horizontalInset(context),
              8,
            ),
            child: FancyReveal(
              index: 0,
              child: Row(
                children: [
                  Text(
                    '覆写',
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '新建覆写',
                    onPressed: () => _create(context, ref),
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: modulesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(child: Text('读取覆写失败: $error')),
              data: (modules) {
                if (modules.isEmpty) {
                  return _EmptyState(onCreate: () => _create(context, ref));
                }
                final profiles = profilesAsync.valueOrNull ?? const <Profile>[];
                return ListView(
                  padding: AppLayout.pagePadding(context, top: 4),
                  children: [
                    for (var index = 0; index < modules.length; index++) ...[
                      FancyReveal(
                        index: index,
                        child: JellyTap(
                          pressedScale: 0.98,
                          child: _ModuleCard(
                            module: modules[index],
                            index: index,
                            total: modules.length,
                            profiles: profiles,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 新建覆写时只打开草稿编辑器，用户点击保存后才真正写入仓库。
  Future<void> _create(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const OverrideModuleEditorPage()),
    );
    ref.invalidate(overrideModulesProvider);
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FancyReveal(
              index: 1,
              child: Icon(Icons.tune, size: 56, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FancyReveal(
              index: 2,
              child: Text('还没有覆写模块', style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 20),
            FancyReveal(
              index: 3,
              child: JellyTap(
                pressedScale: 0.94,
                child: FilledButton.icon(
                  onPressed: onCreate,
                  icon: const Icon(Icons.add),
                  label: const Text('新建覆写'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModuleCard extends ConsumerWidget {
  const _ModuleCard({
    required this.module,
    required this.index,
    required this.total,
    required this.profiles,
  });

  final OverrideModule module;
  final int index;
  final int total;
  final List<Profile> profiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final mountedProfiles = profiles.where((p) => p.overrideIds.contains(module.id)).toList();

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => OverrideModuleEditorPage(moduleId: module.id),
            ),
          );
          ref.invalidate(overrideModulesProvider);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Switch(
                    value: module.enabled,
                    onChanged: (value) async {
                      final store = await OverrideStore.instance();
                      await store.update(module.copyWith(enabled: value));
                      ref.invalidate(overrideModulesProvider);
                      await reloadCurrentProfileIfRunning(ref);
                    },
                  ),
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
                              module.name,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (module.global)
                              _Badge(text: '全局', color: theme.colorScheme.primary),
                            if (mountedProfiles.isNotEmpty)
                              _Badge(
                                text: '挂载 ${mountedProfiles.length}',
                                color: theme.colorScheme.secondary,
                              ),
                            if (module.isEmptyContent)
                              _Badge(text: '空', color: theme.colorScheme.outline),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          mountedProfiles.isEmpty
                              ? (module.global ? '应用到所有配置' : '未挂载到任何配置')
                              : '挂载：${mountedProfiles.map((p) => p.name).join('、')}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  NierMenuButton<String>(
                    tooltip: '更多操作',
                    onSelected: (action) => _onAction(context, ref, action),
                    items: const [
                      NierMenuItem(
                        value: 'mount',
                        label: '挂载与作用范围',
                        icon: Icons.link_rounded,
                      ),
                      NierMenuItem(
                        value: 'rename',
                        label: '重命名',
                        icon: Icons.edit_outlined,
                      ),
                      NierMenuItem(
                        value: 'up',
                        label: '上移',
                        icon: Icons.arrow_upward_rounded,
                      ),
                      NierMenuItem(
                        value: 'down',
                        label: '下移',
                        icon: Icons.arrow_downward_rounded,
                      ),
                      NierMenuItem(
                        value: 'delete',
                        label: '删除',
                        icon: Icons.delete_outline_rounded,
                        destructive: true,
                        dividerBefore: true,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onAction(BuildContext context, WidgetRef ref, String action) async {
    final store = await OverrideStore.instance();
    switch (action) {
      case 'mount':
        if (!context.mounted) return;
        await _showMountDialog(context, ref, store);
        break;
      case 'rename':
        if (!context.mounted) return;
        final controller = TextEditingController(text: module.name);
        final name = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('重命名覆写'),
            content: GlassTextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: '名称', border: OutlineInputBorder()),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
              FilledButton(
                onPressed: () => Navigator.pop(context, controller.text.trim()),
                child: const Text('保存'),
              ),
            ],
          ),
        );
        controller.dispose();
        if (name == null || name.isEmpty) return;
        await store.update(module.copyWith(name: name));
        ref.invalidate(overrideModulesProvider);
        break;
      case 'up':
        await store.move(module.id, -1);
        ref.invalidate(overrideModulesProvider);
        await reloadCurrentProfileIfRunning(ref);
        break;
      case 'down':
        await store.move(module.id, 1);
        ref.invalidate(overrideModulesProvider);
        await reloadCurrentProfileIfRunning(ref);
        break;
      case 'delete':
        if (!context.mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('删除覆写'),
            content: Text('确定删除「${module.name}」吗？已挂载的配置会自动解除挂载。'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
            ],
          ),
        );
        if (confirmed != true) return;
        await store.remove(module.id);
        ref.invalidate(overrideModulesProvider);
        ref.invalidate(profilesProvider);
        await reloadCurrentProfileIfRunning(ref);
        break;
    }
  }

  Future<void> _showMountDialog(BuildContext context, WidgetRef ref, OverrideStore store) async {
    var global = module.global;
    final selected = profiles
        .where((profile) => profile.overrideIds.contains(module.id))
        .map((profile) => profile.id)
        .toSet();

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('挂载与作用范围'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('应用到所有配置'),
                  value: global,
                  onChanged: (value) => setState(() => global = value),
                ),
                if (!global) ...[
                  const Divider(),
                  ...profiles.map(
                    (profile) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(profile.name),
                      value: selected.contains(profile.id),
                      onChanged: (value) => setState(() {
                        if (value == true) {
                          selected.add(profile.id);
                        } else {
                          selected.remove(profile.id);
                        }
                      }),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
          ],
        ),
      ),
    );

    if (result != true) return;
    await store.setMounts(
      module: module,
      global: global,
      profileIds: global ? const [] : selected.toList(),
    );
    ref.invalidate(overrideModulesProvider);
    ref.invalidate(profilesProvider);
    await reloadCurrentProfileIfRunning(ref);
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color});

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
      child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color)),
    );
  }
}
