import 'package:flutter_riverpod/flutter_riverpod.dart';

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
