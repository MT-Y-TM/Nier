import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../ui/app_layout.dart';
import '../../services/profile_store.dart';
import 'import_sheet.dart';

/// 配置管理页：导入、切换、刷新订阅、查看与删除配置。
class ProfilesPage extends ConsumerStatefulWidget {
  const ProfilesPage({super.key});

  @override
  ConsumerState<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends ConsumerState<ProfilesPage> {
  final Set<String> _refreshing = {};

  Future<void> _refreshProfile(Profile profile) async {
    final url = profile.url?.trim();
    if (url == null || url.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('该配置未设置订阅链接，请先补充订阅链接'),
          action: SnackBarAction(
            label: '去编辑',
            onPressed: () => _editProfile(profile),
          ),
        ),
      );
      return;
    }
    if (_refreshing.contains(profile.id)) return;
    setState(() => _refreshing.add(profile.id));
    try {
      final running =
          ref.read(coreControllerProvider).status.state == CoreState.running;
      final content = await _fetchSubscription(
        url,
        useProxy: profile.refreshUseProxy && running,
      );

      final store = await ProfileStore.instance();
      await store.saveOriginal(profile, content);
      if (!mounted) return;
      ref.invalidate(profilesProvider);

      final currentId = ref.read(currentProfileIdProvider);
      if (currentId == profile.id && running) {
        await ref.read(coreControllerProvider.notifier).reloadConfig(profile);
      }
      _snack('订阅已刷新：${profile.name}');
    } catch (e) {
      _snack('刷新失败：$e');
    } finally {
      if (mounted) setState(() => _refreshing.remove(profile.id));
    }
  }

  Future<String> _fetchSubscription(String url, {required bool useProxy}) async {
    if (!useProxy) return _fetchSubscriptionOnce(url, proxy: false);
    try {
      return await _fetchSubscriptionOnce(url, proxy: true);
    } catch (_) {
      return _fetchSubscriptionOnce(url, proxy: false);
    }
  }

  Future<String> _fetchSubscriptionOnce(String url, {required bool proxy}) async {
    final client = io.HttpClient();
    if (proxy) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:7890';
    }
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', 'clash.meta/1.19.34');
      request.headers.set('Accept', 'text/plain, application/yaml, */*');
      final response = await request.close().timeout(const Duration(seconds: 30));
      final bytes = await consolidateHttpClientResponseBytes(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }
      var content = utf8.decode(bytes, allowMalformed: true);
      final trimmed = content.trim();
      if (trimmed.isEmpty) {
        throw Exception('订阅内容为空');
      }
      if (!trimmed.contains('proxies:') && !trimmed.contains('proxy-groups:')) {
        try {
          final decoded = utf8.decode(
            base64Decode(trimmed.replaceAll(RegExp(r'\s'), '')),
            allowMalformed: true,
          );
          if (decoded.contains('proxies:') || decoded.contains('proxy-groups:')) {
            content = decoded;
          }
        } catch (_) {
          // 不是 Base64，按原文处理
        }
      }
      return content;
    } finally {
      client.close(force: true);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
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
                    '可以导入订阅链接或粘贴 YAML 配置',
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
              padding: AppLayout.pagePadding(context, top: 12),
              itemCount: profiles.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final profile = profiles[index];
                return _ProfileTile(
                  profile: profile,
                  selected: profile.id == currentId,
                  refreshing: _refreshing.contains(profile.id),
                  onUse: () async {
                    await ref.read(currentProfileIdProvider.notifier).select(profile.id);
                    final status = ref.read(coreControllerProvider).status;
                    if (status.state == CoreState.running) {
                      await ref.read(coreControllerProvider.notifier).reloadConfig(profile);
                    }
                  },
                  onRefresh: () => _refreshProfile(profile),
                  onEdit: () => _editProfile(profile),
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
                );
              },
            );
          },
        ),
      ),
    );
  }

  Future<void> _editProfile(Profile profile) async {
    final initialContent = await _read(profile.originalPath);
    if (!mounted) return;
    final nameCtrl = TextEditingController(text: profile.name);
    final urlCtrl = TextEditingController(text: profile.url ?? '');
    final contentCtrl = TextEditingController(text: initialContent);
    final intervalCtrl = TextEditingController(
      text: profile.refreshIntervalMinutes.toString(),
    );
    var autoRefresh = profile.autoRefresh;
    var useProxy = profile.refreshUseProxy;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) {
          return AlertDialog(
            title: const Text('编辑订阅配置'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: '配置名称',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      keyboardType: TextInputType.url,
                      onChanged: (_) => setLocal(() {}),
                      decoration: const InputDecoration(
                        labelText: '订阅链接（留空表示本地配置）',
                        hintText: 'https://example.com/subscribe',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: autoRefresh,
                      onChanged: (value) => setLocal(() => autoRefresh = value),
                      title: const Text('开启自动刷新'),
                    ),
                    if (autoRefresh) ...[
                      const SizedBox(height: 4),
                      TextField(
                        controller: intervalCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '刷新间隔（分钟）',
                          hintText: '默认 30',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ],
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: useProxy,
                      onChanged: (value) => setLocal(() => useProxy = value ?? true),
                      title: const Text('使用代理更新'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: contentCtrl,
                      minLines: 4,
                      maxLines: 8,
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        labelText: '当前配置内容 (YAML)',
                        alignLabelWithHint: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) {
      nameCtrl.dispose();
      urlCtrl.dispose();
      contentCtrl.dispose();
      intervalCtrl.dispose();
      return;
    }
    final newName = nameCtrl.text.trim();
    final newUrl = urlCtrl.text.trim();
    final newContent = contentCtrl.text;
    final parsedInterval = int.tryParse(intervalCtrl.text.trim()) ?? 30;
    nameCtrl.dispose();
    urlCtrl.dispose();
    contentCtrl.dispose();
    intervalCtrl.dispose();
    if (newName.isEmpty) {
      _snack('配置名称不能为空');
      return;
    }
    try {
      final store = await ProfileStore.instance();
      final updated = await store.updateProfile(
        profile,
        name: newName,
        url: newUrl,
        autoRefresh: autoRefresh,
        refreshIntervalMinutes: parsedInterval.clamp(1, 10080),
        refreshUseProxy: useProxy,
      );
      final urlChanged = newUrl.isNotEmpty && newUrl != (profile.url ?? '');
      if (urlChanged) {
        ref.invalidate(profilesProvider);
        await _refreshProfile(updated);
      } else {
        if (newContent.trim().isNotEmpty && newContent != initialContent) {
          await store.saveOriginal(updated, newContent);
          final currentId = ref.read(currentProfileIdProvider);
          final running =
              ref.read(coreControllerProvider).status.state == CoreState.running;
          if (currentId == updated.id && running) {
            await ref.read(coreControllerProvider.notifier).reloadConfig(updated);
          }
        }
        ref.invalidate(profilesProvider);
        _snack('配置已更新');
      }
    } catch (error) {
      _snack('保存失败：$error');
    }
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
              style: const TextStyle(fontSize: 11),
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
    required this.refreshing,
    required this.onUse,
    required this.onDelete,
    required this.onView,
    required this.onRefresh,
    required this.onEdit,
  });

  final Profile profile;
  final bool selected;
  final bool refreshing;
  final VoidCallback onUse;
  final VoidCallback onDelete;
  final VoidCallback onView;
  final Future<void> Function()? onRefresh;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: InkWell(
        onTap: onUse,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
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
                          '${_typeLabel(profile.type)} · ${_formatTime(profile.updatedAt)}'
                          '${profile.autoRefresh ? ' · 每${profile.refreshIntervalMinutes}分钟自动刷新' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(onPressed: onView, icon: const Icon(Icons.description_outlined), tooltip: '查看配置'),
                  IconButton(
                    onPressed: refreshing ? null : onRefresh,
                    tooltip: '立即刷新订阅',
                    icon: refreshing
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh),
                  ),
                  IconButton(onPressed: onEdit, icon: const Icon(Icons.edit_outlined), tooltip: '编辑配置'),
                  IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline), tooltip: '删除'),
                ],
              ),
            ],
          ),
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
