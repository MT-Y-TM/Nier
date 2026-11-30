import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../providers.dart';

/// 已加载的代理组。仅在 VPN 运行时可查询，否则返回空列表。
final proxiesProvider = FutureProvider.autoDispose<List<ProxyGroup>>((ref) async {
  final state = ref.watch(coreControllerProvider.select((s) => s.status.state));
  if (state != CoreState.running) return const [];
  ref.watch(proxiesRefreshTickProvider);
  return ref.watch(bridgeProvider).queryProxies();
});

/// 当前连接快照（仅运行时有效）。
final connectionsProvider = FutureProvider.autoDispose<ConnectionsSnapshot>((ref) async {
  final state = ref.watch(coreControllerProvider.select((s) => s.status.state));
  if (state != CoreState.running) return const ConnectionsSnapshot();
  return ref.watch(bridgeProvider).queryConnections();
});

/// 节点排序方式。
enum ProxyNodeSort {
  defaultOrder('默认排序'),
  az('A-Z'),
  delay('延迟低到高');

  const ProxyNodeSort(this.label);
  final String label;
}

/// 当前节点排序方式（仅影响展示顺序，不修改配置）。
final proxyNodeSortProvider = StateProvider<ProxyNodeSort>((ref) => ProxyNodeSort.defaultOrder);

/// 是否使用双列布局展示节点。
final proxyGridProvider = StateProvider<bool>((ref) => false);

/// 分组展开状态（按分组名保存，避免滚动/重排时状态错位）。
final proxyExpandedProvider = StateProvider<Map<String, bool>>((ref) => const {});
