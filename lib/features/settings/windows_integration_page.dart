import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/windows_integration.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';

/// Windows 后台运行、系统托盘与开机自启动设置。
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
          SnackBar(duration: const Duration(seconds: 4), content: Text(error)),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('后台与启动')),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          FancyReveal(
            index: 0,
            child: Text(
              'Windows 集成',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 10),
          FancyReveal(
            index: 1,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  SwitchListTile(
                    value: settings.background,
                    onChanged: (value) =>
                        update(() => controller.setBackground(value)),
                    secondary: Icon(
                      Icons.power_settings_new,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text('关闭窗口时后台运行'),
                    subtitle: const Text('关闭主窗口后隐藏到系统托盘，代理与定时任务继续运行'),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    value: settings.tray,
                    onChanged: (value) =>
                        update(() => controller.setTray(value)),
                    secondary: Icon(
                      Icons.notifications_active_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text('显示系统托盘图标'),
                    subtitle: const Text('可从托盘恢复窗口或退出 Nier；关闭托盘会同时关闭后台运行'),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    value: settings.startup,
                    onChanged: (value) =>
                        update(() => controller.setStartup(value)),
                    secondary: Icon(
                      Icons.rocket_launch_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text('开机自动启动'),
                    subtitle: const Text('登录 Windows 后自动启动；开启后台运行时静默进入托盘'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 2,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 20,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        settings.background
                            ? '后台运行时请从系统托盘菜单选择「退出 Nier」完全退出应用。'
                            : '关闭主窗口将直接退出 Nier。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!Platform.isWindows) ...[
            const SizedBox(height: 12),
            Text(
              '当前平台不支持 Windows 托盘与启动项设置。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
