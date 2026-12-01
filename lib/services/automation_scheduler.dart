import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../models/subscription_userinfo.dart';
import '../providers.dart';
import 'auto_select.dart';
import 'automation_settings.dart';
import 'health_check_settings.dart';
import 'profile_store.dart';

/// 在后台按设置的周期执行：
/// - 自动测速并切换到最低延迟节点；
/// - 定时刷新订阅。
class AutomationScheduler {
  AutomationScheduler(this._ref);

  final Ref _ref;
  Timer? _timer;
  DateTime? _lastAutoSwitch;
  final Map<String, DateTime> _lastProfileRefresh = {};

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _tick() async {
    final settings = await automationSettingsFromPrefs();
    final now = DateTime.now();
    if (settings.autoSwitchEnabled &&
        _isDue(_lastAutoSwitch, now, Duration(minutes: settings.autoSwitchIntervalMinutes))) {
      _lastAutoSwitch = now;
      await _autoSwitchLowestLatency();
    }
    await _refreshDueProfiles(now);
  }

  bool _isDue(DateTime? last, DateTime now, Duration interval) {
    return last == null || now.difference(last) >= interval;
  }

  Future<void> _autoSwitchLowestLatency() async {
    if (_ref.read(coreControllerProvider).status.state != CoreState.running) return;
    try {
      final bridge = _ref.read(bridgeProvider);
      final concurrency = await healthCheckConcurrencyFromPrefs();
      await bridge.healthCheck(concurrency: concurrency);
      final groups = await bridge.queryProxies();
      final plan = planLowestDelaySelections(groups);
      if (plan.isEmpty) return;
      for (final entry in plan.entries) {
        await bridge.selectProxy(entry.key, entry.value);
      }
      _ref.read(proxiesRefreshTickProvider.notifier).state++;
      debugPrint('[Automation] 已自动切换 ${plan.length} 个分组到最低延迟节点');
    } catch (error) {
      debugPrint('[Automation] 自动切换失败: $error');
    }
  }

  Future<void> _refreshDueProfiles(DateTime now) async {
    try {
      final store = await ProfileStore.instance();
      final profiles = await store.list();
      final running = _ref.read(coreControllerProvider).status.state == CoreState.running;
      final currentId = _ref.read(currentProfileIdProvider);
      Profile? refreshedCurrent;
      var anyRefreshed = false;

      for (final profile in profiles) {
        final url = profile.url;
        if (!profile.autoRefresh || url == null || url.isEmpty) continue;
        final last = _lastProfileRefresh[profile.id] ?? profile.updatedAt;
        if (now.difference(last) < Duration(minutes: profile.refreshIntervalMinutes)) {
          continue;
        }
        _lastProfileRefresh[profile.id] = now;
        try {
          final fetched = await _fetchSubscription(
            url,
            useProxy: profile.refreshUseProxy && running,
          );
          await store.saveOriginal(
            profile,
            fetched.content,
            userInfo: fetched.userInfo,
          );
          anyRefreshed = true;
          if (profile.id == currentId) refreshedCurrent = profile;
        } catch (error) {
          debugPrint('[Automation] 刷新 ${profile.name} 失败: $error');
        }
      }
      if (anyRefreshed) {
        _ref.invalidate(profilesProvider);
      }
      if (refreshedCurrent != null && running) {
        await _ref.read(coreControllerProvider.notifier).reloadConfig(refreshedCurrent);
      }
    } catch (error) {
      debugPrint('[Automation] 定时刷新订阅失败: $error');
    }
  }

  Future<({String content, SubscriptionUserInfo? userInfo})> _fetchSubscription(
    String url, {
    required bool useProxy,
  }) async {
    if (!useProxy) return _fetchSubscriptionOnce(url, proxy: false);
    try {
      return await _fetchSubscriptionOnce(url, proxy: true);
    } catch (error) {
      debugPrint('[Automation] 代理刷新失败，回退直连: $error');
      return _fetchSubscriptionOnce(url, proxy: false);
    }
  }

  Future<({String content, SubscriptionUserInfo? userInfo})> _fetchSubscriptionOnce(
    String url, {
    required bool proxy,
  }) async {
    final client = HttpClient();
    if (proxy) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:7890';
    }
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', 'clash.meta/1.19.34');
      request.headers.set('Accept', 'text/plain, application/yaml, */*');
      final response = await request.close().timeout(const Duration(seconds: 30));
      final bytes = await consolidateHttpClientResponseBytes(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final userInfo = SubscriptionUserInfo.parse(
        response.headers.value('subscription-userinfo'),
      );
      var content = utf8.decode(bytes, allowMalformed: true).trim();
      if (content.isEmpty) throw Exception('订阅内容为空');
      if (!content.contains('proxies:') && !content.contains('proxy-groups:')) {
        try {
          final decoded = utf8.decode(
            base64Decode(content.replaceAll(RegExp(r'\s'), '')),
            allowMalformed: true,
          );
          if (decoded.contains('proxies:') || decoded.contains('proxy-groups:')) {
            content = decoded;
          }
        } catch (_) {
          // 不是 Base64，按原文处理
        }
      }
      return (content: content, userInfo: userInfo);
    } finally {
      client.close(force: true);
    }
  }
}

final automationSchedulerProvider = Provider<AutomationScheduler>((ref) {
  final scheduler = AutomationScheduler(ref);
  scheduler.start();
  ref.onDispose(scheduler.dispose);
  return scheduler;
});
