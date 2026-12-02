import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../providers.dart';
import 'health_check_settings.dart';

const _nonTestableNodes = {
  '',
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'COMPATIBLE',
};

/// 全局节点延迟测试状态。
class HealthCheckState {
  const HealthCheckState({
    this.running = false,
    this.showProgress = false,
    this.groupName,
    this.done = 0,
    this.total = 0,
    this.completionSeq = 0,
    this.completionMessage,
  });

  final bool running;

  /// 是否在全局 Shell 展示实时进度气泡与完成提示。
  final bool showProgress;

  /// 本次测速的目标分组名；为 null 表示全量测速。
  final String? groupName;

  final int done;
  final int total;

  /// 每次测速结束时递增，供 UI 监听一次性完成提示。
  final int completionSeq;
  final String? completionMessage;

  HealthCheckState copyWith({
    bool? running,
    bool? showProgress,
    String? groupName,
    bool clearGroupName = false,
    int? done,
    int? total,
    int? completionSeq,
    String? completionMessage,
    bool clearCompletionMessage = false,
  }) {
    return HealthCheckState(
      running: running ?? this.running,
      showProgress: showProgress ?? this.showProgress,
      groupName: clearGroupName ? null : (groupName ?? this.groupName),
      done: done ?? this.done,
      total: total ?? this.total,
      completionSeq: completionSeq ?? this.completionSeq,
      completionMessage: clearCompletionMessage
          ? null
          : (completionMessage ?? this.completionMessage),
    );
  }
}

typedef QueryProxiesFn = Future<List<ProxyGroup>> Function();
typedef RunHealthCheckFn = Future<List<ProxyGroup>> Function({
  String group,
  int concurrency,
});
typedef ReadConcurrencyFn = int Function();

/// 全局单飞（single-flight）节点测速控制器。
///
/// 独立于页面 Widget 生命周期：切换底部 Tab 不会中断正在进行的延迟测试，
/// 也不会因为页面重建而触发并发重入；测速进度与完成状态统一由全局状态驱动。
class HealthCheckController extends StateNotifier<HealthCheckState> {
  HealthCheckController({
    required QueryProxiesFn queryProxies,
    required RunHealthCheckFn healthCheck,
    required ReadConcurrencyFn readConcurrency,
    void Function()? onProxiesChanged,
    Duration pollInterval = const Duration(milliseconds: 350),
  })  : _queryProxies = queryProxies,
        _healthCheck = healthCheck,
        _readConcurrency = readConcurrency,
        _onProxiesChanged = onProxiesChanged,
        _pollInterval = pollInterval,
        super(const HealthCheckState());

  final QueryProxiesFn _queryProxies;
  final RunHealthCheckFn _healthCheck;
  final ReadConcurrencyFn _readConcurrency;
  final void Function()? _onProxiesChanged;
  final Duration _pollInterval;

  Timer? _pollTimer;
  int _runId = 0;

  /// 启动一次延迟测试。
  ///
  /// - 若当前已有测速在运行，不会重复启动内核测速（防止竞态）；
  ///   如果之前是静默后台测速且本次要求展示进度，会立即切为可见进度气泡。
  /// - 返回测速结束后的最新代理组列表（供连接后自动选最低延迟使用）。
  Future<List<ProxyGroup>?> run({
    List<ProxyGroup>? initialGroups,
    String? groupName,
    bool showProgress = true,
  }) async {
    if (state.running) {
      if (showProgress && !state.showProgress) {
        state = state.copyWith(showProgress: true);
      }
      return null;
    }

    final runId = ++_runId;
    List<ProxyGroup> groups;
    if (initialGroups != null && initialGroups.isNotEmpty) {
      groups = initialGroups;
    } else {
      try {
        groups = await _queryProxies();
      } catch (_) {
        groups = const [];
      }
    }
    if (runId != _runId || !mounted) return null;

    final targetGroups = groupName == null
        ? groups
        : groups.where((g) => g.name == groupName);
    final baseline = collectTestableDelays(targetGroups);
    final total = baseline.length;
    final completed = <String>{};

    state = state.copyWith(
      running: true,
      showProgress: showProgress && total > 0,
      groupName: groupName,
      clearGroupName: groupName == null,
      done: 0,
      total: total,
      clearCompletionMessage: true,
    );

    _pollTimer?.cancel();
    var polling = false;
    _pollTimer = Timer.periodic(_pollInterval, (_) async {
      if (polling || runId != _runId || !mounted) return;
      polling = true;
      try {
        final latest = await _queryProxies();
        if (runId != _runId || !mounted) return;
        final matched = groupName == null
            ? latest
            : latest.where((g) => g.name == groupName);
        updateCompletedNodes(matched, baseline, completed);
        if (completed.length != state.done) {
          state = state.copyWith(done: completed.length);
          _onProxiesChanged?.call();
        }
      } catch (_) {
        // 忽略单次轮询异常
      } finally {
        polling = false;
      }
    });

    List<ProxyGroup>? result;
    var timedOut = false;
    try {
      final concurrency = _readConcurrency();
      final timeout = healthCheckWaitTimeout(total, concurrency);
      result = await _healthCheck(
        group: groupName ?? '',
        concurrency: concurrency,
      ).timeout(timeout);
    } on TimeoutException {
      timedOut = true;
    } catch (_) {
      // 内核异常时同样需要收敛状态并关闭进度气泡
    } finally {
      if (runId == _runId) {
        _pollTimer?.cancel();
        _pollTimer = null;
        if (mounted) {
          final shouldNotify = state.showProgress && total > 0;
          String? message;
          if (shouldNotify) {
            if (groupName == null) {
              message = timedOut
                  ? '测速超时结束（已检测 ${completed.length} / $total）'
                  : '节点测速完成（$total / $total）';
            } else {
              message = timedOut
                  ? '「$groupName」测速超时（已检测 ${completed.length} / $total）'
                  : '「$groupName」测速完成（$total / $total）';
            }
          }
          state = state.copyWith(
            running: false,
            showProgress: false,
            clearGroupName: true,
            done: timedOut ? completed.length : total,
            completionSeq: state.completionSeq + 1,
            completionMessage: message,
            clearCompletionMessage: message == null,
          );
          _onProxiesChanged?.call();
        }
      }
    }
    return result;
  }

  /// 停止当前轮询并重置状态（如 VPN 断开时调用）。
  void cancel() {
    _runId++;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (state.running || state.showProgress) {
      state = state.copyWith(
        running: false,
        showProgress: false,
        clearGroupName: true,
        clearCompletionMessage: true,
      );
    }
  }

  @override
  void dispose() {
    _runId++;
    _pollTimer?.cancel();
    _pollTimer = null;
    super.dispose();
  }
}

/// 全局节点测速控制器 Provider。
final StateNotifierProvider<HealthCheckController, HealthCheckState>
    healthCheckControllerProvider =
    StateNotifierProvider<HealthCheckController, HealthCheckState>((ref) {
  final controller = HealthCheckController(
    queryProxies: () => ref.read(bridgeProvider).queryProxies(),
    healthCheck: ({String group = '', int concurrency = 0}) => ref
        .read(bridgeProvider)
        .healthCheck(group: group, concurrency: concurrency),
    readConcurrency: () => ref.read(concurrentHealthCheckProvider),
    onProxiesChanged: () => ref.read(proxiesRefreshTickProvider.notifier).state++,
  );

  // VPN 断开时立即终止轮询与进度气泡，避免残留。
  ref.listen<CoreState>(
    coreControllerProvider.select((s) => s.status.state),
    (previous, next) {
      if (next != CoreState.running) {
        controller.cancel();
      }
    },
  );

  return controller;
});

/// 收集可测速的唯一真实节点及其测速前的基线延迟。
Map<String, int> collectTestableDelays(Iterable<ProxyGroup> groups) {
  final delays = <String, int>{};
  for (final group in groups) {
    for (final node in group.proxies) {
      if (node.isGroup) continue;
      if (_nonTestableNodes.contains(node.name.toUpperCase())) continue;
      delays.putIfAbsent(node.name, () => node.delay);
    }
  }
  return delays;
}

/// 比对最新代理组快照，标记本轮已产生新测速结果的节点。
void updateCompletedNodes(
  Iterable<ProxyGroup> groups,
  Map<String, int> baseline,
  Set<String> completed,
) {
  for (final group in groups) {
    for (final node in group.proxies) {
      final before = baseline[node.name];
      if (before == null || completed.contains(node.name)) continue;
      if ((before == 0 && node.delay > 0) || (before > 0 && node.delay != before)) {
        completed.add(node.name);
      }
    }
  }
}

/// 根据节点数与并发数估算测速最长等待时间（单节点超时 4s），防止弱网下进度气泡无限滞留。
Duration healthCheckWaitTimeout(int total, int concurrency) {
  if (total <= 0) return const Duration(seconds: 15);
  final effectiveConcurrency = concurrency <= 0 ? total : concurrency;
  final waves = (total / effectiveConcurrency).ceil();
  final seconds = (waves * 5 + 10).clamp(15, 90);
  return Duration(seconds: seconds);
}
