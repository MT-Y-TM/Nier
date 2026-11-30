import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models.dart';

/// 「连接后自动选择延迟最低节点」开关，默认关闭。
class AutoSelectSettingsController extends StateNotifier<bool> {
  AutoSelectSettingsController() : super(false) {
    _load();
  }

  static const String prefsKey = 'nier.autoSelect.lowestDelay';

  Future<void> _load() async {
    final value = await autoSelectEnabledFromPrefs();
    if (mounted) state = value;
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, enabled);
    } catch (_) {
      // 忽略持久化失败
    }
  }
}

final autoSelectLowestDelayProvider =
    StateNotifierProvider<AutoSelectSettingsController, bool>(
  (ref) => AutoSelectSettingsController(),
);

/// 供后台逻辑读取开关。
Future<bool> autoSelectEnabledFromPrefs() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(AutoSelectSettingsController.prefsKey) ?? false;
  } catch (_) {
    return false;
  }
}

/// 在 [group] 中挑选延迟最低的可用真实节点；全部超时/未测速时返回 null。
///
/// 会跳过 DIRECT/REJECT 等内置策略以及嵌套的其他代理组。
String? pickLowestDelayNode(ProxyGroup group, Set<String> groupNames) {
  const builtin = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE'};
  ProxyNode? best;
  for (final node in group.proxies) {
    if (builtin.contains(node.name.toUpperCase())) continue;
    if (node.isGroup || groupNames.contains(node.name)) continue;
    if (node.delay <= 0 || node.delay >= 65535) continue;
    if (best == null || node.delay < best.delay) best = node;
  }
  return best?.name;
}

/// 为每个 select 类型分组计算应切换到的节点（分组名 → 节点名）。
/// 已经是最优节点的分组不会出现在结果里。
Map<String, String> planLowestDelaySelections(List<ProxyGroup> groups) {
  final names = {for (final g in groups) g.name};
  final plan = <String, String>{};
  for (final group in groups) {
    if (group.type.toLowerCase() != 'selector') continue;
    final best = pickLowestDelayNode(group, names);
    if (best != null && best != group.now) plan[group.name] = best;
  }
  return plan;
}
