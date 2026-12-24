import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';
import '../../services/app_routing_settings.dart';
import '../../services/profile_store.dart';
import '../../ui/app_layout.dart';

/// 应用分流：选择让哪些应用走 VPN，或让哪些应用绕过 VPN。
class AppRoutingPage extends ConsumerStatefulWidget {
  const AppRoutingPage({super.key});

  @override
  ConsumerState<AppRoutingPage> createState() => _AppRoutingPageState();
}

class _AppRoutingPageState extends ConsumerState<AppRoutingPage> {
  final _searchCtrl = TextEditingController();
  final Map<String, Future<Uint8List?>> _iconCache = {};
  List<InstalledApp> _apps = const [];
  late AppRoutingMode _mode;
  late Set<String> _selected;
  late final Set<String> _pinnedOnEnter;
  bool _showSystem = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appRoutingSettingsProvider);
    _mode = settings.mode;
    _selected = {...settings.packages};
    _pinnedOnEnter = {...settings.packages};
    // 优先完成页面转场后再在后台与独立 Isolate 中加载应用列表，避免卡顿。
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadApps());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    try {
      final raw = await ref.read(bridgeProvider).listInstalledApps();
      final apps = await parseAndSortAppsInIsolate(raw, _pinnedOnEnter);
      if (!mounted) return;
      setState(() {
        _apps = apps;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取应用列表失败：$error';
      });
    }
  }

  Future<Uint8List?> _iconFor(String packageName) {
    return _iconCache.putIfAbsent(
      packageName,
      () => ref.read(bridgeProvider).appIcon(packageName),
    );
  }

  List<InstalledApp> get _filtered {
    final query = _searchCtrl.text.trim().toLowerCase();
    return _apps.where((app) {
      if (!_showSystem && app.isSystem) return false;
      if (query.isEmpty) return true;
      return app.label.toLowerCase().contains(query) ||
          app.packageName.toLowerCase().contains(query);
    }).toList(growable: false);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_mode != AppRoutingMode.off && _selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('请至少选择一个应用，或把分流模式改为关闭'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final settings = AppRoutingSettings(mode: _mode, packages: _selected);
    await ref.read(appRoutingSettingsProvider.notifier).save(settings);

    final wasRunning =
        ref.read(coreControllerProvider).status.state == CoreState.running;
    if (wasRunning) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 3),
            content: Text('分流设置已保存，正在重连以生效…'),
          ),
        );
      }
      final profile = await _currentProfile();
      if (profile != null) {
        final core = ref.read(coreControllerProvider.notifier);
        await core.disconnect();
        await core.connect(profile);
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Text(wasRunning ? '已应用并重连' : '分流设置已保存'),
      ),
    );
  }

  Future<Profile?> _currentProfile() async {
    try {
      final profiles = await ref.read(profilesProvider.future);
      if (profiles.isEmpty) return null;
      final currentId = ref.read(currentProfileIdProvider);
      return profiles.firstWhere(
        (profile) => profile.id == currentId,
        orElse: () => profiles.first,
      );
    } catch (_) {
      return null;
    }
  }

  List<Widget> _headerWidgets(List<InstalledApp> apps, bool allSelected, ThemeData theme) {
    return [
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<AppRoutingMode>(
          segments: const [
            ButtonSegment(value: AppRoutingMode.off, label: Text('关闭', maxLines: 1)),
            ButtonSegment(value: AppRoutingMode.allow, label: Text('仅代理所选', maxLines: 1)),
            ButtonSegment(value: AppRoutingMode.block, label: Text('所选直连', maxLines: 1)),
          ],
          showSelectedIcon: false,
          selected: {_mode},
          onSelectionChanged: (value) => setState(() => _mode = value.first),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          isDense: true,
          hintText: '搜索应用名称或包名',
          prefixIcon: Icon(Icons.search, size: 20),
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          FilterChip(
            label: const Text('显示系统应用'),
            selected: _showSystem,
            onSelected: (value) => setState(() => _showSystem = value),
          ),
          const Spacer(),
          Text('已选 ${_selected.length} 个', style: theme.textTheme.labelMedium),
        ],
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          TextButton(
            onPressed: apps.isEmpty
                ? null
                : () => setState(() {
                      if (allSelected) {
                        for (final app in apps) {
                          _selected.remove(app.packageName);
                        }
                      } else {
                        _selected.addAll(apps.map((app) => app.packageName));
                      }
                    }),
            child: Text(allSelected ? '取消全选' : '全选当前列表'),
          ),
          const Spacer(),
          if (_selected.isNotEmpty)
            TextButton(
              onPressed: () => setState(_selected.clear),
              child: const Text('清空选择'),
            ),
        ],
      ),
      if (_loading)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text(
                  '正在加载应用列表…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        )
      else if (_error != null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        )
      else if (apps.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: Text('没有匹配的应用')),
        ),
    ];
  }

  Widget _appTile(InstalledApp app, ThemeData theme) {
    return CheckboxListTile(
      dense: true,
      value: _selected.contains(app.packageName),
      onChanged: (value) => setState(() {
        if (value ?? false) {
          _selected.add(app.packageName);
        } else {
          _selected.remove(app.packageName);
        }
      }),
      title: Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(app.packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
      secondary: FutureBuilder<Uint8List?>(
        future: _iconFor(app.packageName),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) {
            return CircleAvatar(
              radius: 18,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              child: Icon(Icons.android, size: 20, color: theme.colorScheme.primary),
            );
          }
          return ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.memory(
              bytes,
              width: 36,
              height: 36,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final apps = _filtered;
    final allSelected = apps.isNotEmpty &&
        apps.every((app) => _selected.contains(app.packageName));
    final headers = _headerWidgets(apps, allSelected, theme);

    return Scaffold(
      appBar: AppBar(
        title: const Text('应用分流'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('保存并应用'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView.builder(
        padding: AppLayout.pagePadding(context, bottom: 32),
        itemCount: headers.length + (_loading || _error != null ? 0 : apps.length),
        itemBuilder: (context, index) {
          if (index < headers.length) return headers[index];
          return _appTile(apps[index - headers.length], theme);
        },
      ),
    );
  }
}
