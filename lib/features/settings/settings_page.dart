import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../services/app_performance_settings.dart';
import '../../services/app_routing_settings.dart';
import '../../services/auto_select.dart';
import '../../services/health_check_settings.dart';
import '../../ui/app_layout.dart';
import '../update/update_page.dart';
import 'about_page.dart';
import 'app_routing_page.dart';
import 'theme_settings_page.dart';

/// 设置页：只保留入口，具体配置进入二级页面。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = ref.watch(coreControllerProvider.select((s) => s.status));
    final concurrency = ref.watch(concurrentHealthCheckProvider);
    final routing = ref.watch(appRoutingSettingsProvider);

    return ListView(
      padding: AppLayout.pagePadding(context),
      children: [
        Text('设置', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        _SettingsEntryCard(
          icon: Icons.palette_outlined,
          title: '主题与外观',
          subtitle: '颜色、明暗模式、背景、字体、圆角与液态玻璃效果',
          onTap: () => _push(context, const ThemeSettingsPage()),
        ),
        const SizedBox(height: 10),
        _SettingsEntryCard(
          icon: Icons.apps,
          title: '应用分流',
          subtitle: routing.mode == AppRoutingMode.off
              ? '所有应用统一走 VPN'
              : '${routing.mode.label} · 已选 ${routing.packages.length} 个应用',
          onTap: () => _push(context, const AppRoutingPage()),
        ),
        const SizedBox(height: 10),
        _SettingsEntryCard(
          icon: Icons.system_update_alt_outlined,
          title: '应用更新',
          subtitle: '检查并下载新版本',
          onTap: () => _push(context, const UpdatePage()),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.speed_outlined, color: theme.colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('并发测速', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(
                            concurrency == 0
                                ? '不设上限：一次性检测全部节点'
                                : '最多同时检测 $concurrency 个节点（0 为不设上限）',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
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
        const SizedBox(height: 10),
        Card(
          child: SwitchListTile(
            value: ref.watch(autoSelectLowestDelayProvider),
            onChanged: (value) =>
                ref.read(autoSelectLowestDelayProvider.notifier).setEnabled(value),
            secondary: Icon(Icons.bolt_outlined, color: theme.colorScheme.primary),
            title: const Text('连接后自动选择最低延迟节点'),
            subtitle: const Text('连接成功后自动测速，并为每个手动选择分组切换到延迟最低的可用节点'),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: SwitchListTile(
            value: ref.watch(releaseMemoryInBackgroundProvider),
            onChanged: (value) => ref
                .read(releaseMemoryInBackgroundProvider.notifier)
                .setReleaseMemoryInBackground(value),
            secondary: Icon(Icons.memory_outlined, color: theme.colorScheme.primary),
            title: const Text('后台释放界面内存'),
            subtitle: const Text('应用不在前台时释放界面与图片资源，只保留代理服务；返回后自动恢复'),
          ),
        ),
        const SizedBox(height: 10),
        _SettingsEntryCard(
          icon: Icons.info_outline,
          title: '关于',
          subtitle: '版本 ${status.coreVersion.isEmpty ? '' : '· 内核 ${status.coreVersion}'}',
          onTap: () => _push(context, const AboutPage()),
        ),

      ],
    );
  }

  static void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

}

class _SettingsEntryCard extends StatelessWidget {
  const _SettingsEntryCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

