import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/windows_integration.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';

/// Windows 后台运行、系统托盘与开机自启动设置（拆分为 3 张独立卡片）。
class WindowsIntegrationPage extends ConsumerWidget {
  const WindowsIntegrationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings = ref.watch(windowsIntegrationProvider);
    final controller = ref.read(windowsIntegrationProvider.notifier);

    Future<void> update(Future<String?> Function() action) async {
      final error = await action();
      if (!context.mounted) return;
      if (error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(duration: const Duration(seconds: 3), content: Text(error)),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('后台与启动')),
      body: ListView(
        padding: AppLayout.pagePadding(context, top: 12, bottom: 32),
        children: [
          FancyReveal(
            index: 0,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                value: settings.background,
                onChanged: (value) =>
                    update(() => controller.setBackground(value)),
                secondary: Icon(
                  Icons.power_settings_new,
                  color: theme.colorScheme.primary,
                ),
                title: const Text('关闭窗口时后台运行'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 1,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                value: settings.tray,
                onChanged: (value) => update(() => controller.setTray(value)),
                secondary: Icon(
                  Icons.notifications_active_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: const Text('显示系统托盘图标'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 2,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                value: settings.startup,
                onChanged: (value) =>
                    update(() => controller.setStartup(value)),
                secondary: Icon(
                  Icons.rocket_launch_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: const Text('开机自动启动'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
