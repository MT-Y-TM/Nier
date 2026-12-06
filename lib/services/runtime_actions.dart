import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../features/proxies/proxies_providers.dart';
import '../providers.dart';
import 'profile_store.dart';

/// 在 VPN 已连接时，把当前配置重新生成并热加载。
///
/// 用于配置/覆写/订阅切换等场景，避免要求用户先断开再连接。
/// 返回 null 表示无需热加载或热加载成功，否则返回错误信息。
Future<String?> reloadCurrentProfileIfRunning(WidgetRef ref) async {
  try {
    // 不依赖本地缓存的状态，直接询问内核，避免刚切页/刚连接时状态滞后。
    final status = await ref.read(bridgeProvider).status();
    if (status.state != CoreState.running) return null;

    var currentId = ref.read(currentProfileIdProvider);
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    if (profiles.isEmpty) return null;
    currentId ??= profiles.first.id;
    Profile? current;
    for (final profile in profiles) {
      if (profile.id == currentId) {
        current = profile;
        break;
      }
    }
    if (current == null) return null;

    final ok =
        await ref.read(coreControllerProvider.notifier).reloadConfig(current);
    if (!ok) {
      return ref.read(coreControllerProvider).message ?? '热重载失败';
    }
    // 规则/代理/连接缓存必须失效，否则界面仍显示热加载前的数据。
    ref.invalidate(rulesProvider);
    ref.invalidate(proxiesProvider);
    ref.invalidate(connectionsProvider);
    return null;
  } catch (error) {
    return '热重载异常: $error';
  }
}
