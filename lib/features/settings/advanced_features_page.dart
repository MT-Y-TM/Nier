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
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.speed_outlined, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Text('并发测速', style: theme.textTheme.titleSmall),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    concurrency == 0
                        ? '不设上限：一次性检测全部节点'
                        : '最多同时检测 $concurrency 个节点（0 为不设上限）',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('0（不设上限）', style: theme.textTheme.labelSmall),
                      Text('64', style: theme.textTheme.labelSmall),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: SwitchListTile(
              value: autoSelect,
              onChanged: (value) =>
                  ref.read(autoSelectLowestDelayProvider.notifier).setEnabled(value),
              secondary: Icon(Icons.bolt_outlined, color: theme.colorScheme.primary),
              title: const Text('连接后自动选择最低延迟节点'),
              subtitle: const Text('连接成功并完成测速后，为每个手动选择分组切换到延迟最低的可用节点'),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  value: automation.autoSwitchEnabled,
                  onChanged: (value) =>
                      controller.save(automation.copyWith(autoSwitchEnabled: value)),
                  secondary: Icon(Icons.autorenew, color: theme.colorScheme.primary),
                  title: const Text('自动刷新并切换最低延迟节点'),
                  subtitle: const Text('连接期间按设定周期重新测速，并自动切换到延迟最低的节点'),
                ),
                if (automation.autoSwitchEnabled)
                  ListTile(
                    dense: true,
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
          const SizedBox(height: 8),
          Card(
            child: SwitchListTile(
              value: releaseMemory,
              onChanged: (value) => ref
                  .read(releaseMemoryInBackgroundProvider.notifier)
                  .setReleaseMemoryInBackground(value),
              secondary: Icon(Icons.memory_outlined, color: theme.colorScheme.primary),
              title: const Text('后台释放界面内存'),
              subtitle: const Text('应用不在前台时释放界面与图片资源，只保留代理服务；返回后自动恢复'),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  value: automation.subscriptionRefreshEnabled,
                  onChanged: (value) => controller.save(
                    automation.copyWith(subscriptionRefreshEnabled: value),
                  ),
                  secondary: Icon(Icons.update, color: theme.colorScheme.primary),
                  title: const Text('定时刷新订阅'),
                  subtitle: const Text('按设定周期自动刷新所有订阅链接，并热加载当前配置'),
                ),
                if (automation.subscriptionRefreshEnabled) ...[
                  ListTile(
                    dense: true,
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
                    subtitle: const Text('开启后优先通过本地代理端口下载订阅，代理不可用时回退直连'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '定时任务由应用内后台计时器执行；若系统清理了应用进程，下次启动后会重新开始计时。',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
