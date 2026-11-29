import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../services/health_check_settings.dart';
import '../../ui/app_layout.dart';
import '../update/update_page.dart';
import 'about_page.dart';
import 'theme_settings_page.dart';

/// 设置页：只保留入口，具体配置进入二级页面。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = ref.watch(coreControllerProvider.select((s) => s.status));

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
          icon: Icons.system_update_alt_outlined,
          title: '应用更新',
          subtitle: '检查并下载新版本',
          onTap: () => _push(context, const UpdatePage()),
        ),
        const SizedBox(height: 10),
        Card(
          child: SwitchListTile(
            value: ref.watch(concurrentHealthCheckProvider),
            onChanged: (value) =>
                ref.read(concurrentHealthCheckProvider.notifier).setEnabled(value),
            secondary: const Icon(Icons.speed_outlined),
            title: const Text('并发测速'),
            subtitle: const Text('同时检测 20 个节点，测速更快；低端设备可关闭后逐个检测'),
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

