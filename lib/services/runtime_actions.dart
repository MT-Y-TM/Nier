import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../providers.dart';
import 'profile_store.dart';

/// 在 VPN 已连接时，把当前配置重新生成并热加载。
///
/// 用于配置/覆写/订阅切换等场景，避免要求用户先断开再连接。
Future<void> reloadCurrentProfileIfRunning(WidgetRef ref) async {
  if (ref.read(coreControllerProvider).status.state != CoreState.running) {
    return;
  }
  var currentId = ref.read(currentProfileIdProvider);
  try {
    final store = await ProfileStore.instance();
    final profiles = await store.list();
    if (profiles.isEmpty) return;
    currentId ??= profiles.first.id;
    Profile? current;
    for (final profile in profiles) {
      if (profile.id == currentId) {
        current = profile;
        break;
      }
    }
    if (current == null) return;
    await ref.read(coreControllerProvider.notifier).reloadConfig(current);
  } catch (_) {
    // 热加载失败时保留当前运行配置，由界面上的状态提示错误
  }
}
