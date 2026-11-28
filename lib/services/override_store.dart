import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/override_module.dart';
import 'profile_store.dart';

/// 覆写模块仓库。
///
/// 数据保存在应用支持目录下：
///   overrides/modules.json   模块列表（含内容）
/// 每个配置通过 meta.json 中的 `overrideIds` 记录挂载的模块（按顺序生效）。
class OverrideStore {
  static OverrideStore? _instance;

  final File _file;
  List<OverrideModule> _modules = const [];
  bool _loaded = false;

  OverrideStore._(this._file);

  static Future<OverrideStore> instance() async {
    if (_instance != null) return _instance!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'overrides'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final store = OverrideStore._(File(p.join(dir.path, 'modules.json')));
    await store._load();
    _instance = store;
    return store;
  }

  Future<void> _load() async {
    if (_loaded) return;
    try {
      if (await _file.exists()) {
        _modules = OverrideModule.listFromJson(await _file.readAsString());
      }
    } catch (_) {
      _modules = const [];
    }
    _loaded = true;
  }

  Future<void> _save() async {
    await _file.writeAsString(OverrideModule.listToJson(_modules));
  }

  List<OverrideModule> get modules => List.unmodifiable(_modules);

  OverrideModule? byId(String id) {
    for (final module in _modules) {
      if (module.id == id) return module;
    }
    return null;
  }

  Future<OverrideModule> add({String? name, String? content}) async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final module = OverrideModule(
      id: id,
      name: name?.trim().isNotEmpty == true ? name!.trim() : '新建覆写',
      content: content ?? '',
      updatedAt: DateTime.now(),
    );
    _modules = [..._modules, module];
    await _save();
    return module;
  }

  Future<void> update(OverrideModule module) async {
    _modules = [
      for (final item in _modules)
        if (item.id == module.id) module.copyWith(updatedAt: DateTime.now()) else item,
    ];
    await _save();
  }

  Future<void> remove(String id) async {
    _modules = _modules.where((item) => item.id != id).toList();
    await _save();
    // 从所有配置的挂载列表中移除
    final store = await ProfileStore.instance();
    for (final profile in await store.list()) {
      if (profile.overrideIds.contains(id)) {
        await store.setOverrideIds(
          profile,
          profile.overrideIds.where((item) => item != id).toList(),
        );
      }
    }
  }

  Future<void> move(String id, int delta) async {
    final index = _modules.indexWhere((item) => item.id == id);
    if (index < 0) return;
    final target = index + delta;
    if (target < 0 || target >= _modules.length) return;
    final list = [..._modules];
    final item = list.removeAt(index);
    list.insert(target, item);
    _modules = list;
    await _save();
  }

  /// 当前配置需要应用的模块，顺序：先全局模块（按列表顺序），再按挂载顺序。
  Future<List<OverrideModule>> modulesForProfile(Profile profile) async {
    final applied = <String>{};
    final result = <OverrideModule>[];
    for (final module in _modules) {
      if (module.enabled && module.global && applied.add(module.id)) {
        result.add(module);
      }
    }
    for (final id in profile.overrideIds) {
      final module = byId(id);
      if (module != null && module.enabled && applied.add(module.id)) {
        result.add(module);
      }
    }
    return result;
  }

  /// 保存“挂载到哪些配置”的设置（同时可更新全局标记）。
  Future<void> setMounts({
    required OverrideModule module,
    required bool global,
    required List<String> profileIds,
  }) async {
    await update(module.copyWith(global: global));
    final store = await ProfileStore.instance();
    for (final profile in await store.list()) {
      final shouldMount = profileIds.contains(profile.id);
      final mounted = profile.overrideIds.contains(module.id);
      if (shouldMount && !mounted) {
        await store.setOverrideIds(profile, [...profile.overrideIds, module.id]);
      } else if (!shouldMount && mounted) {
        await store.setOverrideIds(
          profile,
          profile.overrideIds.where((id) => id != module.id).toList(),
        );
      }
    }
  }
}
