import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../services/app_routing_settings.dart';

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

class _InstalledAppPickerSheet extends ConsumerStatefulWidget {
  const _InstalledAppPickerSheet({required this.initial});

  final Set<String> initial;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(bridgeProvider).listInstalledApps();
      final pinned = _pinnedOnEnter;
      final apps = await Isolate.run(() => InstalledApp.parseAndSort(raw, pinned));
      if (!mounted) return;
      setState(() {
        _apps = apps;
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
            Text('选择应用', style: theme.textTheme.titleMedium),
            const Spacer(),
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
          decoration: const InputDecoration(
            isDense: true,
            hintText: '搜索应用名称或包名',
            prefixIcon: Icon(Icons.search, size: 20),
            border: OutlineInputBorder(),
          ),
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
                secondary: FutureBuilder<Uint8List?>(
                  future: _iconFor(app.packageName),
                  builder: (context, snapshot) {
                    final bytes = snapshot.data;
                    if (bytes == null) {
                      return CircleAvatar(
                        radius: 18,
                        backgroundColor: theme.colorScheme.surfaceContainerHighest,
                        child: Icon(
                          Icons.android,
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
            },
          ),
        ),
      ],
    );
  }
}
