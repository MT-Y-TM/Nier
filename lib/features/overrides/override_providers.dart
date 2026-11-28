import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../services/profile_store.dart';
import '../proxies/proxies_providers.dart';

import '../../models/override_module.dart';
import '../../services/override_store.dart';

/// 覆写模块仓库。
final overrideStoreProvider = FutureProvider<OverrideStore>((ref) async {
  return OverrideStore.instance();
});

/// 覆写模块列表（可刷新）。
final overrideModulesProvider = FutureProvider<List<OverrideModule>>((ref) async {
  final store = await ref.watch(overrideStoreProvider.future);
  return store.modules;
});

/// 规则动作可选目标：内置策略 + 当前配置中的代理组。
final ruleActionTargetsProvider = FutureProvider<List<String>>((ref) async {
  final targets = <String>{'DIRECT', 'REJECT'};
  try {
    final groups = await ref.watch(proxiesProvider.future);
    for (final group in groups) {
      targets.add(group.name);
      for (final node in group.proxies) {
        targets.add(node.name);
      }
    }
  } catch (_) {
    // 未连接时忽略，回退到配置文件里的分组
  }
  if (targets.length <= 2) {
    try {
      final profiles = await ref.watch(profilesProvider.future);
      final currentId = ref.watch(currentProfileIdProvider);
      Profile? current;
      for (final profile in profiles) {
        if (profile.id == currentId) current = profile;
      }
      if (current != null) {
        final map = await (await ProfileStore.instance()).readOriginalMap(current);
        final groups = map['proxy-groups'];
        if (groups is List) {
          for (final group in groups) {
            if (group is Map && group['name'] is String) {
              targets.add(group['name'] as String);
            }
          }
        }
        final proxies = map['proxies'];
        if (proxies is List) {
          for (final proxy in proxies) {
            if (proxy is Map && proxy['name'] is String) {
              targets.add(proxy['name'] as String);
            }
          }
        }
      }
    } catch (_) {
      // 无法读取配置时只提供内置策略
    }
  }
  return targets.toList();
});