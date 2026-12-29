import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../providers.dart';
import '../../services/app_routing_settings.dart';
import '../../services/windows_apps.dart';
import '../../ui/windows_title_bar.dart';

/// 从已安装应用中选择一个或多个应用（供分流模板使用）。
Future<Set<String>?> showInstalledAppPicker(
  BuildContext context, {
  Set<String> initial = const {},
}) {
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SizedBox(
      height: MediaQuery.of(context).size.height * 0.86,
      child: _InstalledAppPickerSheet(initial: initial),
    ),
  );
}

/// 从已安装应用中单选一个应用（供连接页单应用网络监控使用）。
Future<InstalledApp?> showSingleAppPicker(BuildContext context) {
  return showModalBottomSheet<InstalledApp>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SizedBox(
      height: MediaQuery.of(context).size.height * 0.86,
      child: const _InstalledAppPickerSheet(
        initial: {},
        singleSelect: true,
      ),
    ),
  );
}

class _InstalledAppPickerSheet extends ConsumerStatefulWidget {
  const _InstalledAppPickerSheet({
    required this.initial,
    this.singleSelect = false,
  });

  final Set<String> initial;
  final bool singleSelect;

  @override
  ConsumerState<_InstalledAppPickerSheet> createState() =>
      _InstalledAppPickerSheetState();
}

class _InstalledAppPickerSheetState
    extends ConsumerState<_InstalledAppPickerSheet> {
  final _searchCtrl = TextEditingController();
  final Map<String, Future<Uint8List?>> _iconCache = {};
  List<InstalledApp> _apps = const [];
  late final Set<String> _selected = {...widget.initial};
  late final Set<String> _pinnedOnEnter = {...widget.initial};
  bool _loading = true;
  bool _showSystem = false;
  String? _error;
  StreamSubscription<List<String>>? _dropSub;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _dropSub = WindowsTitleBarBridge.onFilesDropped.listen(_handleDropped);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _dropSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(bridgeProvider).listInstalledApps();
      final apps = await parseAndSortAppsInIsolate(raw, _pinnedOnEnter);
      if (!mounted) return;
      final existing = {for (final a in apps) a.packageName.toLowerCase()};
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
      setState(() {
        _apps = extras.isEmpty ? apps : <InstalledApp>[...extras, ...apps];
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _handleDropped(List<String> paths) async {
    if (!Platform.isWindows || !mounted) return;
    final resolved = await WindowsApps.resolvePaths(paths);
    if (!mounted || resolved.isEmpty) return;
    _addResolved(resolved);
  }

  Future<void> _pickExeOrShortcut() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择应用 (.exe) 或快捷方式 (.lnk)',
      type: FileType.custom,
      allowedExtensions: const ['exe', 'lnk'],
      allowMultiple: true,
    );
    if (result == null || result.files.isEmpty) return;
    await _handleDropped(
      result.files.map((f) => f.path).whereType<String>().toList(),
    );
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
            hintText: r'例如 C:\Program Files\App\app.exe 或 msedge.exe',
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
    _addResolved([
      InstalledApp(
        packageName: cleaned,
        label: label.isEmpty ? cleaned : label,
        isSystem: false,
      ),
    ]);
  }

  void _addResolved(List<InstalledApp> resolved) {
    final existing = {
      for (final a in _apps) a.packageName.toLowerCase(): a,
    };
    final added = <InstalledApp>[];
    for (final app in resolved) {
      final key = app.packageName.toLowerCase();
      final target = existing[key];
      if (target != null) {
        _selected.add(target.packageName);
      } else {
        existing[key] = app;
        added.add(app);
        _selected.add(app.packageName);
      }
    }
    setState(() {
      if (added.isNotEmpty) {
        _apps = <InstalledApp>[...added, ..._apps];
      }
    });
    if (widget.singleSelect && resolved.isNotEmpty && mounted) {
      Navigator.pop(context, resolved.first);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final apps = _filtered;
    final headers = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(
          children: [
            Text(
              widget.singleSelect ? '选择要监控的应用（单选）' : '选择应用',
              style: theme.textTheme.titleMedium,
            ),
            const Spacer(),
            if (!widget.singleSelect)
              TextButton(
                onPressed: () => Navigator.pop(context, _selected),
                child: const Text('确定'),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            isDense: true,
            hintText: Platform.isWindows ? '搜索应用名称、进程名或路径' : '搜索应用名称或包名',
            prefixIcon: const Icon(Icons.search, size: 20),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      if (Platform.isWindows)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(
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
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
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
        ),
    ];

    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            itemCount: headers.length +
                (_loading || _error != null ? 0 : apps.length),
            itemBuilder: (context, index) {
              if (index < headers.length) return headers[index];
              final app = apps[index - headers.length];
              final iconWidget = FutureBuilder<Uint8List?>(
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
              );
              if (widget.singleSelect) {
                return ListTile(
                  dense: true,
                  leading: iconWidget,
                  title: Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    app.packageName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => Navigator.pop(context, app),
                );
              }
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
                subtitle: Text(
                  app.packageName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                secondary: iconWidget,
              );
            },
          ),
        ),
      ],
    );
  }
}
