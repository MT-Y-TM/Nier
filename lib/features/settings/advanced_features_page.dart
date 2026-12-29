import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_performance_settings.dart';
import '../../services/auto_select.dart';
import '../../services/automation_settings.dart';
import '../../services/health_check_settings.dart';
import '../../services/ui_motion_settings.dart';
import '../../ui/app_layout.dart';
import '../../ui/nier_select.dart';
import '../../ui/fancy_motion.dart';
import 'mcp_settings_card.dart';

/// 高级功能：测速并发、自动选节点、后台内存、定时任务。
class AdvancedFeaturesPage extends ConsumerWidget {
  const AdvancedFeaturesPage({super.key});

  static const _switchIntervals = [5, 10, 15, 30, 60, 120];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final concurrency = ref.watch(concurrentHealthCheckProvider);
    final autoSelect = ref.watch(autoSelectLowestDelayProvider);
    final automation = ref.watch(automationSettingsProvider);
    final releaseMemory = ref.watch(releaseMemoryInBackgroundProvider);
    final fancyAnimations = ref.watch(fancyAnimationsProvider);
    final controller = ref.read(automationSettingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('高级功能')),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          FancyReveal(
            index: 0,
            child: Card(
              child: SwitchListTile(
                value: fancyAnimations,
                onChanged: (value) => ref
                    .read(fancyAnimationsProvider.notifier)
                    .setEnabled(value),
                secondary: Icon(
                  Icons.auto_awesome,
                  color: theme.colorScheme.primary,
                ),
                title: const Text('更好看的动画！'),
                subtitle: const Text('页面转场、连接光晕、卡片依次入场等动效'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 1,
            child: Card(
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
                    trailing: NierSelect<int>(
                      compact: true,
                      value: _switchIntervals.contains(automation.autoSwitchIntervalMinutes)
                          ? automation.autoSwitchIntervalMinutes
                          : 30,
                      items: [
                        for (final minutes in _switchIntervals)
                          NierSelectItem(
                            value: minutes,
                            label: '$minutes 分钟',
                          ),
                      ],
                      onChanged: (value) {
                        controller.save(
                          automation.copyWith(autoSwitchIntervalMinutes: value),
                        );
                      },
                    ),
                  ),
              ],
            ),
            ),
          ),
          const SizedBox(height: 12),
          const FancyReveal(
            index: 2,
            child: McpSettingsCard(),
          ),
          if (!Platform.isWindows) ...[
            const SizedBox(height: 12),
            FancyReveal(
              index: 3,
              child: Card(
                child: SwitchListTile(
                  value: releaseMemory,
                  onChanged: (value) => ref
                      .read(releaseMemoryInBackgroundProvider.notifier)
                      .setReleaseMemoryInBackground(value),
                  secondary: Icon(Icons.memory_outlined, color: theme.colorScheme.primary),
                  title: const Text('后台释放界面内存'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
