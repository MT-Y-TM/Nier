import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_performance_settings.dart';
import '../../services/auto_select.dart';
import '../../services/automation_settings.dart';
import '../../services/health_check_settings.dart';
import '../../ui/app_layout.dart';

/// 高级功能：测速并发、自动选节点、后台内存、定时任务。
class AdvancedFeaturesPage extends ConsumerWidget {
  const AdvancedFeaturesPage({super.key});

  static const _switchIntervals = [5, 10, 15, 30, 60, 120];
  static const _refreshIntervals = [1, 3, 6, 12, 24];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final concurrency = ref.watch(concurrentHealthCheckProvider);
    final autoSelect = ref.watch(autoSelectLowestDelayProvider);
    final automation = ref.watch(automationSettingsProvider);
    final releaseMemory = ref.watch(releaseMemoryInBackgroundProvider);
    final controller = ref.read(automationSettingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('高级功能')),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.speed_outlined, color: theme.colorScheme.primary),
                          const SizedBox(width: 12),
                          Text('并发测速', style: theme.textTheme.titleSmall),
                          const Spacer(),
                          Text(
                            concurrency == 0 ? '不设上限' : '$concurrency',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: concurrency.clamp(0, 64).toDouble(),
                        min: 0,
                        max: 64,
                        divisions: 64,
                        label: concurrency == 0 ? '不设上限' : '$concurrency',
                        onChanged: (value) => ref
                            .read(concurrentHealthCheckProvider.notifier)
                            .setConcurrency(value.round()),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  value: autoSelect,
                  onChanged: (value) =>
                      ref.read(autoSelectLowestDelayProvider.notifier).setEnabled(value),
                  secondary: Icon(Icons.bolt_outlined, color: theme.colorScheme.primary),
                  title: const Text('连接后自动选择最低延迟节点'),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  value: automation.autoSwitchEnabled,
                  onChanged: (value) =>
                      controller.save(automation.copyWith(autoSwitchEnabled: value)),
                  secondary: Icon(Icons.autorenew, color: theme.colorScheme.primary),
                  title: const Text('定时切换最低延迟节点'),
                ),
                if (automation.autoSwitchEnabled)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: const Text('刷新周期'),
                    trailing: DropdownButton<int>(
                      value: _switchIntervals.contains(automation.autoSwitchIntervalMinutes)
                          ? automation.autoSwitchIntervalMinutes
                          : 30,
                      items: [
                        for (final minutes in _switchIntervals)
                          DropdownMenuItem(
                            value: minutes,
                            child: Text('$minutes 分钟'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        controller.save(
                          automation.copyWith(autoSwitchIntervalMinutes: value),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  value: releaseMemory,
                  onChanged: (value) => ref
                      .read(releaseMemoryInBackgroundProvider.notifier)
                      .setReleaseMemoryInBackground(value),
                  secondary: Icon(Icons.memory_outlined, color: theme.colorScheme.primary),
                  title: const Text('后台释放界面内存'),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  value: automation.subscriptionRefreshEnabled,
                  onChanged: (value) => controller.save(
                    automation.copyWith(subscriptionRefreshEnabled: value),
                  ),
                  secondary: Icon(Icons.update, color: theme.colorScheme.primary),
                  title: const Text('定时刷新订阅'),
                ),
                if (automation.subscriptionRefreshEnabled) ...[
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: const Text('刷新周期'),
                    trailing: DropdownButton<int>(
                      value: _refreshIntervals.contains(automation.subscriptionRefreshIntervalHours)
                          ? automation.subscriptionRefreshIntervalHours
                          : 6,
                      items: [
                        for (final hours in _refreshIntervals)
                          DropdownMenuItem(
                            value: hours,
                            child: Text('$hours 小时'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        controller.save(
                          automation.copyWith(subscriptionRefreshIntervalHours: value),
                        );
                      },
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    value: automation.subscriptionRefreshUseProxy,
                    onChanged: (value) => controller.save(
                      automation.copyWith(subscriptionRefreshUseProxy: value),
                    ),
                    title: const Text('使用代理更新订阅'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
