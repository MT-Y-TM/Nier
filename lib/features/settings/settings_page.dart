import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_routing_settings.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../../ui/smooth_scroll.dart';
import 'about_page.dart';
import 'advanced_features_page.dart';
import 'app_routing_page.dart';
import 'external_resources_page.dart';
import 'kernel_settings_page.dart';
import 'theme_settings_page.dart';
import 'windows_integration_page.dart';

/// 设置页：只保留入口，具体配置进入二级页面。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final routing = ref.watch(appRoutingSettingsProvider);
    final isWindows = Platform.isWindows;

    final entries = <Widget>[
      _SettingsEntryCard(
        icon: Icons.palette_outlined,
        title: '主题与外观',
        onTap: () => _push(context, const ThemeSettingsPage()),
      ),
      if (!isWindows)
        _SettingsEntryCard(
          icon: Icons.apps,
          title: '应用分流',
          subtitle: routing.mode == AppRoutingMode.off
              ? null
              : '${routing.mode.label} · ${routing.packages.length} 个',
          onTap: () => _push(context, const AppRoutingPage()),
        ),
      if (isWindows)
        _SettingsEntryCard(
          icon: Icons.desktop_windows_outlined,
          title: '后台与启动',
          subtitle: '后台运行、系统托盘与开机自启动',
          onTap: () => _push(context, const WindowsIntegrationPage()),
        ),
      _SettingsEntryCard(
        icon: Icons.memory,
        title: '内核设置',
        subtitle: '混合 / SOCKS / HTTP 端口',
        onTap: () => _push(context, const KernelSettingsPage()),
      ),
      _SettingsEntryCard(
        icon: Icons.folder_copy_outlined,
        title: '外部资源',
        subtitle: 'GeoSite / GeoIP 数据更新与恢复',
        onTap: () => _push(context, const ExternalResourcesPage()),
      ),
      _SettingsEntryCard(
        icon: Icons.tune,
        title: '高级功能',
        onTap: () => _push(context, const AdvancedFeaturesPage()),
      ),
      _SettingsEntryCard(
        icon: Icons.info_outline,
        title: '关于',
        onTap: () => _push(context, const AboutPage()),
      ),
    ];

    return ListView(
      padding: AppLayout.pagePadding(context),
      children: [
        FancyReveal(
          index: 0,
          child: Text(
            '设置',
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 16),
        for (var i = 0; i < entries.length; i++) ...[
          FancyReveal(
            index: i + 1,
            child: JellyTap(
              pressedScale: 0.97,
              child: entries[i],
            ),
          ),
          if (i < entries.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  static void _push(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SmoothScrollScope(child: page),
      ),
    );
  }
}

class _SettingsEntryCard extends StatelessWidget {
  const _SettingsEntryCard({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
          child: Row(
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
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
