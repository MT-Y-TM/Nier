import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nier/core/models.dart';
import 'package:nier/services/health_check_controller.dart';

ProxyGroup _group(String name, List<ProxyNode> proxies) => ProxyGroup(
      name: name,
      type: 'Selector',
      now: proxies.isEmpty ? '' : proxies.first.name,
      proxies: proxies,
    );

void main() {
  group('collectTestableDelays & updateCompletedNodes', () {
    test('skips groups and built-in non-testable nodes and deduplicates', () {
      final groups = [
        _group('Proxy', const [
          ProxyNode(name: 'DIRECT', type: 'Direct', delay: 0),
          ProxyNode(name: 'Auto', type: 'URLTest', delay: 0, isGroup: true),
          ProxyNode(name: 'HK-01', type: 'VMess', delay: 0),
          ProxyNode(name: 'JP-01', type: 'Trojan', delay: 120),
        ]),
        _group('GLOBAL', const [
          ProxyNode(name: 'HK-01', type: 'VMess', delay: 0),
          ProxyNode(name: 'REJECT', type: 'Reject', delay: 0),
        ]),
      ];

      final baseline = collectTestableDelays(groups);
      expect(baseline, {'HK-01': 0, 'JP-01': 120});

      final completed = <String>{};
      updateCompletedNodes(
        [
          _group('Proxy', const [
            ProxyNode(name: 'HK-01', type: 'VMess', delay: 85),
            ProxyNode(name: 'JP-01', type: 'Trojan', delay: 120),
          ]),
        ],
        baseline,
        completed,
      );
      expect(completed, {'HK-01'});

      updateCompletedNodes(
        [
          _group('Proxy', const [
            ProxyNode(name: 'HK-01', type: 'VMess', delay: 85),
            ProxyNode(name: 'JP-01', type: 'Trojan', delay: 98),
          ]),
        ],
        baseline,
        completed,
      );
      expect(completed, {'HK-01', 'JP-01'});
    });

    test('healthCheckWaitTimeout clamps between 15s and 90s', () {
      expect(healthCheckWaitTimeout(0, 5), const Duration(seconds: 15));
      expect(healthCheckWaitTimeout(1, 5), const Duration(seconds: 15));
      expect(healthCheckWaitTimeout(20, 5), const Duration(seconds: 30));
      expect(healthCheckWaitTimeout(200, 1), const Duration(seconds: 90));
    });
  });

  group('HealthCheckController', () {
    test('enforces single-flight and promotes silent check to visible', () async {
      final completer = Completer<List<ProxyGroup>>();
      var healthCheckCalls = 0;
      var refreshCalls = 0;
      var currentGroups = [
        _group('Proxy', const [
          ProxyNode(name: 'HK-01', type: 'VMess', delay: 0),
          ProxyNode(name: 'JP-01', type: 'Trojan', delay: 0),
        ]),
      ];

      final controller = HealthCheckController(
        queryProxies: () async => currentGroups,
        healthCheck: ({String group = '', int concurrency = 0}) {
          healthCheckCalls++;
          return completer.future;
        },
        readConcurrency: () => 5,
        onProxiesChanged: () => refreshCalls++,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      // 先启动一次后台静默测速
      final firstRun = controller.run(showProgress: false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.state.running, isTrue);
      expect(controller.state.showProgress, isFalse);
      expect(controller.state.total, 2);
      expect(healthCheckCalls, 1);

      // 期间手动触发测速：不重复发起内核测速，直接升级为可见进度
      final duplicate = await controller.run(
        initialGroups: currentGroups,
        showProgress: true,
      );
      expect(duplicate, isNull);
      expect(healthCheckCalls, 1);
      expect(controller.state.showProgress, isTrue);

      // 模拟轮询期间测完 1 个节点
      currentGroups = [
        _group('Proxy', const [
          ProxyNode(name: 'HK-01', type: 'VMess', delay: 75),
          ProxyNode(name: 'JP-01', type: 'Trojan', delay: 0),
        ]),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(controller.state.done, 1);

      // 结束测速
      final doneGroups = [
        _group('Proxy', const [
          ProxyNode(name: 'HK-01', type: 'VMess', delay: 75),
          ProxyNode(name: 'JP-01', type: 'Trojan', delay: 110),
        ]),
      ];
      completer.complete(doneGroups);
      final result = await firstRun;

      expect(result, doneGroups);
      expect(controller.state.running, isFalse);
      expect(controller.state.showProgress, isFalse);
      expect(controller.state.done, 2);
      expect(controller.state.completionSeq, 1);
      expect(controller.state.completionMessage, '节点测速完成（2 / 2）');
      expect(refreshCalls, greaterThanOrEqualTo(1));
    });

    test('cancel stops polling and ignores late completion', () async {
      final completer = Completer<List<ProxyGroup>>();
      final initial = [
        _group('Proxy', const [
          ProxyNode(name: 'HK-01', type: 'VMess', delay: 0),
        ]),
      ];

      final controller = HealthCheckController(
        queryProxies: () async => initial,
        healthCheck: ({String group = '', int concurrency = 0}) =>
            completer.future,
        readConcurrency: () => 5,
        pollInterval: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);

      final runFuture = controller.run(initialGroups: initial);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.state.running, isTrue);

      controller.cancel();
      expect(controller.state.running, isFalse);
      expect(controller.state.showProgress, isFalse);
      expect(controller.state.completionSeq, 0);

      completer.complete(initial);
      await runFuture;
      expect(controller.state.running, isFalse);
      expect(controller.state.completionSeq, 0);
      expect(controller.state.completionMessage, isNull);
    });
  });
}
