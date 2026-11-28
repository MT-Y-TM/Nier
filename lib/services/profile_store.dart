import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'config_composer.dart';
import 'package:path_provider/path_provider.dart';

/// 一个代理配置（订阅或本地文件）。
///
/// 目录结构：
///   profiles/<id>/config.yaml   原始配置（只读，永不修改）
///   profiles/<id>/override.yaml 用户覆写（可选）
///   profiles/<id>/runtime.yaml  合并后的最终运行配置（每次启动/覆写变更时重新生成）
///   profiles/<id>/meta.json     元信息
class Profile {
  final String id;
  final String name;
  final String type;
  final String? url;
  final DateTime updatedAt;
  final String dirPath;

  const Profile({
    required this.id,
    required this.name,
    required this.type,
    required this.dirPath,
    required this.updatedAt,
    this.url,
  });

  String get originalPath => p.join(dirPath, 'config.yaml');
  String get overridePath => p.join(dirPath, 'override.yaml');
  String get runtimePath => p.join(dirPath, 'runtime.yaml');
  String get metaPath => p.join(dirPath, 'meta.json');

  bool get hasOverride => File(overridePath).existsSync();

  Profile copyWith({String? name, DateTime? updatedAt}) {
    return Profile(
      id: id,
      name: name ?? this.name,
      type: type,
      url: url,
      updatedAt: updatedAt ?? this.updatedAt,
      dirPath: dirPath,
    );
  }

  Map<String, dynamic> toMeta() => {
        'id': id,
        'name': name,
        'type': type,
        'url': url,
        'updatedAt': updatedAt.toIso8601String(),
      };

  static Profile fromMeta(String dirPath, Map<String, dynamic> meta) {
    return Profile(
      id: meta['id'] as String? ?? p.basename(dirPath),
      name: meta['name'] as String? ?? '未命名配置',
      type: meta['type'] as String? ?? 'manual',
      url: meta['url'] as String?,
      updatedAt: DateTime.tryParse(meta['updatedAt'] as String? ?? '') ?? DateTime.now(),
      dirPath: dirPath,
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
    );
    await File(p.join(dir.path, 'config.yaml')).writeAsString(yaml);
    await File(p.join(dir.path, 'meta.json')).writeAsString(jsonEncode(profile.toMeta()));
    return profile;
  }

  Future<void> saveMeta(Profile profile) async {
    await File(profile.metaPath).writeAsString(jsonEncode(profile.toMeta()));
  }

  Future<void> saveOriginal(Profile profile, String yaml) async {
    await File(profile.originalPath).writeAsString(yaml);
    await saveMeta(profile.copyWith(updatedAt: DateTime.now()));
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

  /// 读取用户覆写（不存在时返回空覆写）。
  Future<OverrideConfig> readOverride(Profile profile) async {
    final file = File(profile.overridePath);
    if (!await file.exists()) return OverrideConfig.empty;
    return OverrideConfig.fromYaml(await file.readAsString());
  }

  /// 生成最终运行配置（原始配置 + 覆写合并），写入 runtime.yaml。
  ///
  /// 原始 config.yaml 不会被修改；覆写变化后重新调用本方法即可重新生成。
  Future<String> composeRuntime(Profile profile) async {
    final yaml = await composeRuntimeYaml(profile);
    await File(profile.runtimePath).writeAsString(yaml);
    return profile.runtimePath;
  }

  /// 仅计算最终 YAML（用于预览），不写文件。
  Future<String> composeRuntimeYaml(Profile profile) async {
    final base = await readOriginalMap(profile);
    final override = await readOverride(profile);
    return ConfigComposer.composeToYaml(base, override);
  }

  /// 创建内置的直连测试配置，用于验证 VPN/TUN 链路是否打通。
  Future<Profile> createDirectTestProfile() async {
    const yaml = '''
# Nier 直连测试配置：所有流量直连，用于验证 VPN/TUN 接管是否正常
mixed-port: 7890
mode: rule
log-level: info
dns:
  enable: true
  ipv6: false
  nameserver:
    - 223.5.5.5
    - 119.29.29.29
proxies:
  - name: DIRECT-NODE
    type: direct
    udp: true
proxy-groups:
  - name: 节点选择
    type: select
    proxies:
      - DIRECT-NODE
rules:
  - MATCH,节点选择
''';
    return addFromYaml(yaml, name: '直连测试配置', type: 'builtin');
  }
}
