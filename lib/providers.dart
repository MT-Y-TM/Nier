import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/bridge.dart';
import '../core/windows_bridge.dart';
import '../core/effective_node.dart';
import '../core/models.dart';
import 'features/proxies/proxies_providers.dart';
import '../services/auto_select.dart';
import '../services/app_routing_settings.dart';
import '../services/health_check_controller.dart';
import '../services/health_check_settings.dart';
import '../services/kernel_settings.dart';
import '../services/profile_store.dart';
import '../services/proxy_selection_store.dart';

/// Android 原生桥。
final bridgeProvider = Provider<NierBridge>((ref) {
  if (Platform.isWindows) {
    final bridge = WindowsNierBridge();
    ref.onDispose(bridge.disposeBridge);
    return bridge;
  }
  return NierBridge();
});

/// 本地配置仓库。
final profileStoreProvider = FutureProvider<ProfileStore>((ref) async {
  return ProfileStore.instance();
});

/// 配置列表（可刷新）。
final profilesProvider = FutureProvider<List<Profile>>((ref) async {
  final store = await ref.watch(profileStoreProvider.future);
  return store.list();
});

/// 当前选中的配置 id。
final currentProfileIdProvider =
    StateNotifierProvider<CurrentProfileController, String?>(
  (ref) => CurrentProfileController(),
);

class CurrentProfileController extends StateNotifier<String?> {
  CurrentProfileController() : super(null) {
    _load();
  }

  Future<File> _file() async {
    final store = await ProfileStore.instance();
    return File(p.join(store.root.parent.path, 'current_profile'));
  }

  Future<void> _load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final content = (await file.readAsString()).trim();
        state = content.isEmpty ? null : content;
      }
    } catch (_) {
      // 忽略读取失败
    }
  }

  /// 直接从磁盘读取当前选中的配置 id，避免启动早期与异步 `_load()` 竞态。
  static Future<String?> readPersistedId() async {
    try {
      final store = await ProfileStore.instance();
      final file = File(p.join(store.root.parent.path, 'current_profile'));
      if (await file.exists()) {
        final content = (await file.readAsString()).trim();
        return content.isEmpty ? null : content;
      }
    } catch (_) {}
    return null;
  }

  Future<void> select(String? id) async {
    state = id;
    try {
      final file = await _file();
      await file.writeAsString(id ?? '');
    } catch (_) {
      // 忽略写入失败
    }
  }
}

/// 运行时状态汇总。
class CoreRuntimeState {
  final CoreStatus status;
  final TrafficInfo traffic;
  final List<LogEntry> logs;
  final bool busy;
  final String? message;

  const CoreRuntimeState({
    this.status = const CoreStatus(),
    this.traffic = const TrafficInfo(),
    this.logs = const [],
    this.busy = false,
    this.message,
  });

  CoreRuntimeState copyWith({
    CoreStatus? status,
    TrafficInfo? traffic,
    List<LogEntry>? logs,
    bool? busy,
    String? message,
    bool clearMessage = false,
  }) {
    return CoreRuntimeState(
      status: status ?? this.status,
      traffic: traffic ?? this.traffic,
      logs: logs ?? this.logs,
      busy: busy ?? this.busy,
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

final StateNotifierProvider<CoreController, CoreRuntimeState>
    coreControllerProvider =
    StateNotifierProvider<CoreController, CoreRuntimeState>(
  (ref) => CoreController(
    ref.watch(bridgeProvider),
    onProxiesChanged: () => ref.read(proxiesRefreshTickProvider.notifier).state++,
    onConfigReloaded: () {
      ref.invalidate(rulesProvider);
      ref.invalidate(proxiesProvider);
      ref.invalidate(connectionsProvider);
    },
    runBackgroundHealthCheck: () =>
        ref.read(healthCheckControllerProvider.notifier).run(showProgress: false),
  ),
);

/// 后台自动切换节点后递增，让代理列表重新查询。
final StateProvider<int> proxiesRefreshTickProvider = StateProvider<int>((ref) => 0);

class CoreController extends StateNotifier<CoreRuntimeState> {
  CoreController(
    this._bridge, {
    this.onProxiesChanged,
    this.onConfigReloaded,
    this.runBackgroundHealthCheck,
  }) : super(const CoreRuntimeState()) {
    _subscription = _bridge.events().listen(_onEvent);
    refresh();
  }

  final NierBridge _bridge;

  /// 后台自动切换节点后通知界面刷新代理列表。
  final void Function()? onProxiesChanged;

  /// 配置热重载/切换完成后刷新代理组、规则与连接查询缓存。
  final void Function()? onConfigReloaded;

  /// 复用全局单飞测速控制器，避免连接后后台测速与用户手动测速并发竞态。
  final Future<List<ProxyGroup>?> Function()? runBackgroundHealthCheck;
  StreamSubscription<Map<String, dynamic>>? _subscription;

  /// 记录上一次用户期望的连接状态（仅由主动连接/断开更新，关机或退出进程时不覆盖）。
  static const lastConnectedPrefsKey = 'nier.core.last_connected.v1';

  static Future<bool> lastConnectedFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(lastConnectedPrefsKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _setLastConnected(bool connected) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(lastConnectedPrefsKey, connected);
    } catch (_) {}
  }

  /// 连接失败自动测速切换的冷却时间（20 秒内不重复触发，防止死循环）。
  static const Duration autoFailoverCooldown = Duration(seconds: 20);
  DateTime? _lastAutoFailoverAt;
  bool _autoFailoverInFlight = false;

  Future<void> refresh() async {
    try {
      final status = await _bridge.status();
      state = state.copyWith(status: status);
      if (status.state == CoreState.running) {
        final traffic = await _bridge.queryTraffic();
        state = state.copyWith(traffic: traffic);
      }
    } catch (e) {
      state = state.copyWith(message: '读取内核状态失败: $e');
    }
  }

  void _onEvent(Map<String, dynamic> event) {
    switch (event['type']) {
      case 'state':
        final status = CoreStatus.fromMap(event);
        state = state.copyWith(
          status: status,
          traffic: status.state == CoreState.running ? state.traffic : const TrafficInfo(),
        );
        break;
      case 'traffic':
        state = state.copyWith(traffic: TrafficInfo.fromMap(event));
        break;
      case 'log':
        final entry = LogEntry.fromMap(event);
        final logs = List<LogEntry>.from(state.logs)..add(entry);
        if (logs.length > 500) {
          logs.removeRange(0, logs.length - 500);
        }
        state = state.copyWith(logs: logs);
        if (state.status.state == CoreState.running &&
            _isRecoverableConnectionError(entry)) {
          unawaited(_tryAutoFailover());
        }
        break;
    }
  }

  /// 启动 VPN：生成运行配置 → 申请授权 → 启动服务。
  Future<bool> connect(Profile profile) async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      final store = await ProfileStore.instance();
      final runtimePath = await store.composeRuntime(profile);
      final kernelSettings = await applyKernelSettingsToRuntime(runtimePath);

      final validationError = await _bridge.validateConfig(runtimePath);
      if (validationError != null) {
        state = state.copyWith(busy: false, message: '配置无效: $validationError');
        return false;
      }

      final prepared = await _bridge.prepareVpn();
      if (!prepared) {
        state = state.copyWith(busy: false, message: 'VPN 授权被拒绝，无法建立连接');
        return false;
      }

      final routing = await appRoutingSettingsFromPrefs();
      final result = await _bridge.startVpn(
        configPath: runtimePath,
        ipv6: kernelSettings.ipv6,
        routingMode: routing.mode.wire,
        routingPackages: routing.packages.toList(),
      );
      if (result['ok'] != true) {
        state = state.copyWith(
          busy: false,
          message: result['error'] as String? ?? '启动失败',
        );
        return false;
      }
      state = state.copyWith(busy: false);
      unawaited(_setLastConnected(true));
      await refresh();
      unawaited(_onConnectedReady(profile));
      return true;
    } catch (e) {
      state = state.copyWith(busy: false, message: '启动异常: $e');
      return false;
    }
  }

  /// 等待内核真正进入 running 状态（避免 Android startForegroundService
  /// 立即返回 ok:true 时与 TUN/loadConfig 并发竞态），再恢复节点并测延迟。
  Future<void> _onConnectedReady(Profile profile) async {
    var running = state.status.state == CoreState.running;
    for (var attempt = 0; !running && attempt < 40; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      try {
        final status = await _bridge.status();
        if (status.state == CoreState.running) {
          running = true;
          break;
        }
        if (status.state == CoreState.stopped ||
            status.state == CoreState.error) {
          return;
        }
      } catch (_) {
        return;
      }
    }
    if (!running) return;
    await _restoreProxySelections(profile);
    onConfigReloaded?.call();
    unawaited(_quickLatencyCheck(profile));
  }


  /// 连接/重载后重新应用用户记住的分组节点选择。
  Future<void> _restoreProxySelections(Profile profile) async {
    try {
      final store = await ProxySelectionStore.instance();
      final remembered = store.forProfile(profile.id);
      if (remembered.isEmpty) return;

      // 内核刚启动时代理列表可能还没准备好，短暂重试以确保选择能落下去。
      List<ProxyGroup> groups = const [];
      for (var attempt = 0; attempt < 12; attempt++) {
        try {
          groups = await _bridge.queryProxies();
        } catch (_) {
          groups = const [];
        }
        if (groups.isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      if (groups.isEmpty) return;


      Future<void> applyOnce() async {
        List<ProxyGroup> current;
        try {
          current = await _bridge.queryProxies();
        } catch (_) {
          return;
        }
        final byName = {for (final group in current) group.name: group};
        for (final entry in remembered.entries) {
          final group = byName[entry.key];
          if (group == null) continue;
          if (group.type.toLowerCase() != 'selector') continue;
          if (group.now == entry.value) continue;
          if (!group.proxies.any((node) => node.name == entry.value)) continue;
          await _bridge.selectProxy(entry.key, entry.value);
        }
      }

      await applyOnce();
      // 内核初始化可能在校验后再次重置选择，延迟一段时间再校正一次。
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      await applyOnce();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await applyOnce();
    } catch (_) {
      // 恢复选择失败不影响正常连接
    }
  }
  /// 连接成功后后台主动做一次并发延迟检测，尽快得到可用节点延迟。
  ///
  /// 开启「自动选择最低延迟节点」时，测速完成后为每个 select 分组切换到延迟最低的节点。
  Future<void> _quickLatencyCheck(Profile profile) async {
    try {
      final groups = runBackgroundHealthCheck != null
          ? await runBackgroundHealthCheck!()
          : await _bridge.healthCheck(
              concurrency: await healthCheckConcurrencyFromPrefs(),
            );
      if (groups == null || groups.isEmpty) return;
      if (!await autoSelectEnabledFromPrefs()) return;

      final plan = planLowestDelaySelections(groups);
      if (plan.isEmpty) return;
      final store = await ProxySelectionStore.instance();
      for (final entry in plan.entries) {
        final ok = await _bridge.selectProxy(entry.key, entry.value);
        if (ok) await store.save(profile.id, entry.key, entry.value);
      }
      onProxiesChanged?.call();
    } catch (_) {
      // 自动测速/选择失败不影响连接
    }
  }

  /// 判断日志是否属于可尝试切换节点恢复的连接错误。
  static bool _isRecoverableConnectionError(LogEntry entry) {
    final msg = entry.message.toLowerCase();
    if (!entry.isError && !entry.isWarning) return false;
    if (msg.contains('healthcheck') || msg.contains('urltest')) return false;
    const patterns = [
      'dial tcp',
      'dial udp',
      'connect error',
      'context deadline exceeded',
      'connection refused',
      'connection reset by peer',
      'network is unreachable',
      'i/o timeout',
      'proxy error',
    ];
    return patterns.any(msg.contains);
  }

  /// 遇到连接错误时自动重新测速并切换到延迟最低的可用节点（严格 20 秒冷却）。
  Future<void> _tryAutoFailover() async {
    if (_autoFailoverInFlight) return;
    final now = DateTime.now();
    final last = _lastAutoFailoverAt;
    if (last != null && now.difference(last) < autoFailoverCooldown) return;
    _lastAutoFailoverAt = now;
    _autoFailoverInFlight = true;
    try {
      final groups = runBackgroundHealthCheck != null
          ? await runBackgroundHealthCheck!()
          : await _bridge.healthCheck(
              concurrency: await healthCheckConcurrencyFromPrefs(),
            );
      if (groups == null || groups.isEmpty) return;
      final plan = planLowestDelaySelections(groups);
      if (plan.isEmpty) return;
      for (final entry in plan.entries) {
        await _bridge.selectProxy(entry.key, entry.value);
      }
      onProxiesChanged?.call();
    } catch (_) {
      // 自动容错失败不影响当前运行状态
    } finally {
      _autoFailoverInFlight = false;
    }
  }

  Future<void> disconnect() async {
    if (state.busy) return;
    state = state.copyWith(busy: true, clearMessage: true);
    unawaited(_setLastConnected(false));
    try {
      await _bridge.stopVpn();
    } catch (e) {
      state = state.copyWith(message: '停止失败: $e');
    } finally {
      state = state.copyWith(busy: false);
    }
  }

  Future<bool> setMode(ProxyMode mode) async {
    if (state.status.mode == mode) return true;
    final previous = state.status;
    state = state.copyWith(status: previous.copyWith(mode: mode), clearMessage: true);
    try {
      final ok = await _bridge.setMode(mode);
      if (!ok) {
        state = state.copyWith(status: previous, message: '模式切换失败');
      }
      return ok;
    } catch (e) {
      state = state.copyWith(status: previous, message: '模式切换失败: $e');
      return false;
    }
  }

  /// 配置变更后热加载（不重启 VPN）。
  Future<bool> reloadConfig(Profile profile) async {
    state = state.copyWith(busy: true, clearMessage: true);
    try {
      final store = await ProfileStore.instance();
      final runtimePath = await store.composeRuntime(profile);
      await applyKernelSettingsToRuntime(runtimePath);
      final validationError = await _bridge.validateConfig(runtimePath);
      if (validationError != null) {
        state = state.copyWith(busy: false, message: '配置无效: $validationError');
        return false;
      }
      final loadError = await _bridge.loadConfig(runtimePath);
      if (loadError != null) {
        state = state.copyWith(busy: false, message: '配置加载失败: $loadError');
        return false;
      }
      state = state.copyWith(busy: false);
      await refresh();
      onConfigReloaded?.call();
      await _restoreProxySelections(profile);
      onConfigReloaded?.call();
      return true;
    } catch (e) {
      state = state.copyWith(busy: false, message: '重新加载失败: $e');
      return false;
    }
  }

  void clearLogs() {
    state = state.copyWith(logs: const []);
  }

  /// 后台/最小化时裁剪内存中的界面日志列表，只保留最近少量记录。
  void trimLogsForBackground({int keep = 50}) {
    if (state.logs.length <= keep) return;
    state = state.copyWith(logs: state.logs.sublist(state.logs.length - keep));
  }

  void clearMessage() {
    state = state.copyWith(clearMessage: true);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// 主导航当前 Tab（首页=0，代理=1，连接=2，日志=3，覆写=4，设置=5）。
final shellTabProvider = StateProvider<int>((ref) => 0);

/// 运行中内核的分流规则。
final rulesProvider = FutureProvider.autoDispose<List<ProxyRule>>((ref) async {
  final state = ref.watch(coreControllerProvider.select((s) => s.status.state));
  if (state != CoreState.running) return const [];
  return ref.watch(bridgeProvider).queryRules();
});

/// 规则模式下的默认（最终 MATCH）分流分组名。
final matchTargetGroupProvider = Provider.autoDispose<String?>((ref) {
  final rules = ref.watch(rulesProvider).valueOrNull ?? const <ProxyRule>[];
  for (final rule in rules.reversed) {
    if (rule.isMatch && rule.adapter.isNotEmpty) return rule.adapter;
  }
  return null;
});

/// 当前模式下实际生效的出口节点。
final effectiveNodeProvider = Provider.autoDispose<EffectiveNode?>((ref) {
  final mode = ref.watch(coreControllerProvider.select((s) => s.status.mode));
  final groups = ref.watch(proxiesProvider).valueOrNull ?? const <ProxyGroup>[];
  final rules = ref.watch(rulesProvider).valueOrNull ?? const <ProxyRule>[];
  return resolveEffectiveNode(groups: groups, rules: rules, mode: mode);
});

/// 代理组节点选择记忆仓库。
final proxySelectionStoreProvider = FutureProvider<ProxySelectionStore>((ref) async {
  return ProxySelectionStore.instance();
});
