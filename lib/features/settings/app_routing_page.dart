import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/models.dart';
import '../../providers.dart';
import '../../services/app_routing_settings.dart';
import '../../services/profile_store.dart';
import '../../services/windows_apps.dart';
import '../../ui/app_layout.dart';
import '../../ui/windows_title_bar.dart';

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
  StreamSubscription<List<String>>? _dropSub;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appRoutingSettingsProvider);
    _mode = settings.mode;
    _selected = {...settings.packages};
    _pinnedOnEnter = {...settings.packages};
    if (Platform.isWindows) {
      _dropSub = WindowsTitleBarBridge.onFilesDropped.listen(_handleDropped);
    }
    // 优先完成页面转场后再在后台与独立 Isolate 中加载应用列表，避免卡顿。
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadApps());
  }

  @override
  void dispose() {
    _dropSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadApps() async {
    try {
      final raw = await ref.read(bridgeProvider).listInstalledApps();
      final apps = await parseAndSortAppsInIsolate(raw, _pinnedOnEnter);
      if (!mounted) return;
      final merged = _mergeCustomSelected(apps);
      setState(() {
        _apps = merged;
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

  /// 确保已选中但不在系统扫描列表中的自定义路径/进程名也显示在列表中。
  List<InstalledApp> _mergeCustomSelected(List<InstalledApp> base) {
    final existing = {
      for (final app in base) app.packageName.toLowerCase(),
    };
    final extras = <InstalledApp>[];
    for (final entry in _selected) {
      if (existing.contains(entry.toLowerCase())) continue;
      final label = (entry.contains(r'\') || entry.contains('/'))
          ? p.basenameWithoutExtension(entry)
          : entry;
      extras.add(
        InstalledApp(
          packageName: entry,
          label: label.isEmpty ? entry : label,
          isSystem: false,
        ),
      );
    }
    if (extras.isEmpty) return base;
    return <InstalledApp>[...extras, ...base];
  }

  Future<void> _handleDropped(List<String> paths) async {
    if (!Platform.isWindows || !mounted) return;
    final resolved = await WindowsApps.resolvePaths(paths);
    if (!mounted) return;
    if (resolved.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('未识别到有效的 .exe 或快捷方式（.lnk）'),
        ),
      );
      return;
    }
    _addResolvedApps(resolved);
  }

  Future<void> _pickExeOrShortcut() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择应用 (.exe) 或快捷方式 (.lnk)',
      type: FileType.custom,
      allowedExtensions: const ['exe', 'lnk'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;
    final paths = result.files
        .map((f) => f.path)
        .whereType<String>()
        .toList(growable: false);
    await _handleDropped(paths);
  }

  Future<void> _addManualEntry() async {
    final ctrl = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加应用路径或进程名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: r'例如 C:\Program Files\App\app.exe 或 app.exe',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(ctrl.text),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (value == null || !mounted) return;
    final cleaned = value.trim().replaceAll('"', '');
    if (cleaned.isEmpty) return;
    if (cleaned.toLowerCase().endsWith('.lnk')) {
      await _handleDropped([cleaned]);
      return;
    }
    final label = (cleaned.contains(r'\') || cleaned.contains('/'))
        ? p.basenameWithoutExtension(cleaned)
        : cleaned;
    _addResolvedApps([
      InstalledApp(
        packageName: cleaned,
        label: label.isEmpty ? cleaned : label,
        isSystem: false,
      ),
    ]);
  }

  void _addResolvedApps(List<InstalledApp> resolved) {
    final existing = {
      for (final app in _apps) app.packageName.toLowerCase(): app,
    };
    final added = <InstalledApp>[];
    var newlySelected = 0;
    for (final app in resolved) {
      final key = app.packageName.toLowerCase();
      final target = existing[key];
      if (target != null) {
        if (_selected.add(target.packageName)) newlySelected++;
      } else {
        existing[key] = app;
        added.add(app);
        if (_selected.add(app.packageName)) newlySelected++;
      }
    }
    setState(() {
      if (added.isNotEmpty) {
        _apps = <InstalledApp>[...added, ..._apps];
      }
      if (_mode == AppRoutingMode.off) {
        _mode = AppRoutingMode.block;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 3),
        content: Text(
          newlySelected > 0
              ? '已添加并勾选 $newlySelected 个应用'
              : '所选应用已在列表中',
        ),
      ),
    );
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
      if (Platform.isWindows) ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: theme.colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.file_upload_outlined,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '可将快捷方式（.lnk）或应用（.exe）直接拖入此窗口添加',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '管理员权限（TUN 模式）下系统可能拦截拖放，也可点击下方按钮选择或粘贴路径。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickExeOrShortcut,
                    icon: const Icon(Icons.folder_open_outlined, size: 18),
                    label: const Text('选择 .exe / .lnk'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _addManualEntry,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('输入路径 / 进程名'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
      TextField(
        controller: _searchCtrl,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          isDense: true,
          hintText: Platform.isWindows ? '搜索应用名称、进程名或路径' : '搜索应用名称或包名',
          prefixIcon: const Icon(Icons.search, size: 20),
          border: const OutlineInputBorder(),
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
              child: Icon(
                Platform.isWindows ? Icons.apps : Icons.android,
                size: 20,
                color: theme.colorScheme.primary,
              ),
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
