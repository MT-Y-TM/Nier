import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../models/subscription_userinfo.dart';
import 'config_composer.dart';
import 'override_store.dart';
import 'package:path_provider/path_provider.dart';

/// 一个代理配置（订阅或本地文件）。
///
/// 目录结构：
///   profiles/{id}/config.yaml   原始配置（只读，永不修改）
///   profiles/{id}/override.yaml 用户覆写（可选）
///   profiles/{id}/runtime.yaml  合并后的最终运行配置（每次启动/覆写变更时重新生成）
///   profiles/{id}/meta.json     元信息
class Profile {
  final String id;
  final String name;
  final String type;
  final String? url;
  final DateTime updatedAt;
  final String dirPath;

  /// 挂载的覆写模块 id（按顺序生效）。
  final List<String> overrideIds;

  /// 该订阅是否开启定时自动刷新、刷新周期（分钟，默认 30）及是否通过代理更新。
  final bool autoRefresh;
  final int refreshIntervalMinutes;
  final bool refreshUseProxy;

  /// 订阅流量配额信息（来自 `subscription-userinfo` 响应头）。
  final SubscriptionUserInfo? userInfo;

  const Profile({
    required this.id,
    required this.name,
    required this.type,
    required this.dirPath,
    required this.updatedAt,
    this.url,
    this.overrideIds = const [],
    this.autoRefresh = false,
    this.refreshIntervalMinutes = 30,
    this.refreshUseProxy = true,
    this.userInfo,
  });

  String get originalPath => p.join(dirPath, 'config.yaml');
  String get overridePath => p.join(dirPath, 'override.yaml');
  String get runtimePath => p.join(dirPath, 'runtime.yaml');
  String get metaPath => p.join(dirPath, 'meta.json');

  bool get hasOverride => File(overridePath).existsSync();

  Profile copyWith({
    String? name,
    String? url,
    DateTime? updatedAt,
    List<String>? overrideIds,
    bool? autoRefresh,
    int? refreshIntervalMinutes,
    bool? refreshUseProxy,
    SubscriptionUserInfo? userInfo,
  }) {
    return Profile(
      id: id,
      name: name ?? this.name,
      type: type,
      url: url ?? this.url,
      updatedAt: updatedAt ?? this.updatedAt,
      dirPath: dirPath,
      overrideIds: overrideIds ?? this.overrideIds,
      autoRefresh: autoRefresh ?? this.autoRefresh,
      refreshIntervalMinutes: refreshIntervalMinutes ?? this.refreshIntervalMinutes,
      refreshUseProxy: refreshUseProxy ?? this.refreshUseProxy,
      userInfo: userInfo ?? this.userInfo,
    );
  }

  Map<String, dynamic> toMeta() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'updatedAt': updatedAt.toIso8601String(),
        'overrideIds': overrideIds,
        'autoRefresh': autoRefresh,
        'refreshIntervalMinutes': refreshIntervalMinutes,
        'refreshUseProxy': refreshUseProxy,
        if (userInfo != null) 'userInfo': userInfo!.toJson(),
      };

  static Profile fromMeta(String dirPath, Map<String, dynamic> meta) {
    final minutesRaw = meta['refreshIntervalMinutes'] as num?;
    final hoursRaw = meta['refreshIntervalHours'] as num?;
    final intervalMinutes = minutesRaw != null
        ? minutesRaw.toInt()
        : (hoursRaw != null ? hoursRaw.toInt() * 60 : 30);
    return Profile(
      id: meta['id'] as String? ?? p.basename(dirPath),
      name: meta['name'] as String? ?? '未命名配置',
      type: meta['type'] as String? ?? 'manual',
      url: meta['url'] as String?,
      updatedAt: DateTime.tryParse(meta['updatedAt'] as String? ?? '') ?? DateTime.now(),
      dirPath: dirPath,
      overrideIds: (meta['overrideIds'] as List? ?? const []).whereType<String>().toList(),
      autoRefresh: meta['autoRefresh'] as bool? ?? false,
      refreshIntervalMinutes: intervalMinutes.clamp(1, 10080),
      refreshUseProxy: meta['refreshUseProxy'] as bool? ?? true,
      userInfo: SubscriptionUserInfo.fromJson(meta['userInfo']),
    );
  }
}

/// 本地配置仓库。
class ProfileStore {
  static ProfileStore? _instance;

  final Directory root;

  ProfileStore(this.root);

  static Future<ProfileStore> instance() async {
    if (_instance != null) return _instance!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'profiles'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _instance = ProfileStore(dir);
    return _instance!;
  }

  Future<List<Profile>> list() async {
    if (!await root.exists()) return const [];
    final entries = await root.list().where((e) => e is Directory).toList();
    final profiles = <Profile>[];
    for (final entry in entries) {
      final metaFile = File(p.join(entry.path, 'meta.json'));
      if (!await metaFile.exists()) continue;
      try {
        final meta = jsonDecode(await metaFile.readAsString());
        if (meta is Map) {
          profiles.add(Profile.fromMeta(entry.path, Map<String, dynamic>.from(meta)));
        }
      } catch (_) {
        // 忽略损坏的元数据
      }
    }
    profiles.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return profiles;
  }

  Future<Profile> addFromYaml(
    String yaml, {
    String? name,
    String? url,
    String type = 'manual',
    SubscriptionUserInfo? userInfo,
  }) async {
    final id = DateTime.now().millisecondsSinceEpoch.toString();
    final dir = Directory(p.join(root.path, id));
    await dir.create(recursive: true);
    final profile = Profile(
      id: id,
      name: name?.trim().isNotEmpty == true ? name!.trim() : '配置 $id',
      type: type,
      url: url,
      updatedAt: DateTime.now(),
      dirPath: dir.path,
      userInfo: userInfo,
    );
    await File(p.join(dir.path, 'config.yaml')).writeAsString(yaml);
    await File(p.join(dir.path, 'meta.json')).writeAsString(jsonEncode(profile.toMeta()));
    return profile;
  }

  /// 更新配置名称、订阅链接与独立自动刷新设置（不修改原始 YAML）。
  Future<Profile> updateProfile(
    Profile profile, {
    required String name,
    String? url,
    bool? autoRefresh,
    int? refreshIntervalMinutes,
    bool? refreshUseProxy,
  }) async {
    final trimmedUrl = (url ?? '').trim();
    final updated = Profile(
      id: profile.id,
      name: name.trim().isEmpty ? profile.name : name.trim(),
      type: trimmedUrl.isNotEmpty ? 'url' : profile.type,
      url: trimmedUrl.isEmpty ? null : trimmedUrl,
      updatedAt: DateTime.now(),
      dirPath: profile.dirPath,
      overrideIds: profile.overrideIds,
      autoRefresh: trimmedUrl.isEmpty ? false : (autoRefresh ?? profile.autoRefresh),
      refreshIntervalMinutes: (refreshIntervalMinutes ?? profile.refreshIntervalMinutes).clamp(1, 10080),
      refreshUseProxy: refreshUseProxy ?? profile.refreshUseProxy,
      userInfo: profile.userInfo,
    );
    await saveMeta(updated);
    return updated;
  }

  Future<void> saveMeta(Profile profile) async {
    await File(profile.metaPath).writeAsString(jsonEncode(profile.toMeta()));
  }

  Future<void> saveOriginal(
    Profile profile,
    String yaml, {
    SubscriptionUserInfo? userInfo,
  }) async {
    await File(profile.originalPath).writeAsString(yaml);
    await saveMeta(
      profile.copyWith(
        updatedAt: DateTime.now(),
        userInfo: userInfo ?? profile.userInfo,
      ),
    );
  }

  Future<void> saveOverride(Profile profile, String? yaml) async {
    final file = File(profile.overridePath);
    if (yaml == null || yaml.trim().isEmpty) {
      if (await file.exists()) await file.delete();
    } else {
      await file.writeAsString(yaml);
    }
    await saveMeta(profile.copyWith(updatedAt: DateTime.now()));
  }

  Future<void> delete(Profile profile) async {
    final dir = Directory(profile.dirPath);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// 保存配置挂载的覆写模块 id 列表。
  Future<void> setOverrideIds(Profile profile, List<String> ids) async {
    await saveMeta(profile.copyWith(overrideIds: ids, updatedAt: DateTime.now()));
  }

  /// 读取原始配置（YAML → Map）。
  Future<Map<String, dynamic>> readOriginalMap(Profile profile) async {
    final original = File(profile.originalPath);
    if (!await original.exists()) {
      throw StateError('配置文件不存在: ${profile.originalPath}');
    }
    final content = await original.readAsString();
    final loaded = loadYaml(content);
    if (loaded is! Map) {
      throw const FormatException('原始配置必须是 YAML Map');
    }
    return toPlainMap(loaded);
  }

  /// 读取旧版单配置覆写（不存在时返回空覆写）。
  ///
  /// 新版本使用「覆写模块 + 挂载」，这里仅为兼容旧数据保留。
  Future<OverrideConfig> readOverride(Profile profile) async {
    final file = File(profile.overridePath);
    if (!await file.exists()) return OverrideConfig.empty;
    return OverrideConfig.fromYaml(await file.readAsString());
  }

  /// 生成最终运行配置（原始配置 + 挂载的覆写模块），写入 runtime.yaml。
  ///
  /// 原始 config.yaml 不会被修改；覆写变化后重新调用本方法即可重新生成。
  Future<String> composeRuntime(Profile profile) async {
    final yaml = await composeRuntimeYaml(profile);
    await File(profile.runtimePath).writeAsString(yaml);
    return profile.runtimePath;
  }

  /// 仅计算最终 YAML（用于预览），不写文件。
  Future<String> composeRuntimeYaml(Profile profile) async {
    var working = await readOriginalMap(profile);

    // 依次应用：全局覆写模块 → 当前配置挂载的覆写模块（按挂载顺序）
    final overrideStore = await OverrideStore.instance();
    final modules = await overrideStore.modulesForProfile(profile);
    for (final module in modules) {
      if (module.content.trim().isEmpty) continue;
      try {
        final override = OverrideConfig.fromYaml(module.content);
        working = ConfigComposer.compose(working, override);
      } on FormatException catch (e) {
        throw FormatException('覆写「${module.name}」无效：${e.message}');
      }
    }

    // 兼容旧版本保存的单配置 override.yaml
    final legacy = await readOverride(profile);
    if (!legacy.isEmpty) {
      working = ConfigComposer.compose(working, legacy);
    }

    return YamlWriter.write(working);
  }
}
