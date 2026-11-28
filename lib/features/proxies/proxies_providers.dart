import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';

/// 已加载的代理组。仅在 VPN 运行时可查询，否则返回空列表。
final proxiesProvider = FutureProvider.autoDispose<List<ProxyGroup>>((ref) async {
  final state = ref.watch(coreControllerProvider.select((s) => s.status.state));
  if (state != CoreState.running) return const [];
  return ref.watch(bridgeProvider).queryProxies();
});

/// 当前连接快照（仅运行时有效）。
final connectionsProvider = FutureProvider.autoDispose<ConnectionsSnapshot>((ref) async {
  final state = ref.watch(coreControllerProvider.select((s) => s.status.state));
  if (state != CoreState.running) return const ConnectionsSnapshot();
  return ref.watch(bridgeProvider).queryConnections();
});
