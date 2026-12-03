import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../providers.dart';
import '../../ui/app_layout.dart';
import '../easter_egg/easter_egg.dart';
import '../update/app_update_controller.dart';
import '../update/update_settings_card.dart';

/// 关于页面：应用版本、内核信息与说明。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final status = ref.watch(coreControllerProvider.select((s) => s.status));
    final appVersion = ref.watch(appVersionProvider).valueOrNull ?? '—';

    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      EasterEggSlot(
                        slot: EasterEggRegistry.slotAboutLogo,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.asset(
                            'assests/app_logo.png',
                            width: 68,
                            height: 68,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Nier',
                              style: theme.textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              Platform.isWindows
                                  ? '基于 Flutter 与 Mihomo 内核的 Windows 代理客户端'
                                  : '基于 Flutter 与 Mihomo 内核的 Android 代理客户端',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ok = await launchUrl(
                        Uri.parse('https://github.com/MT-Y-TM/Nier'),
                        mode: LaunchMode.externalApplication,
                      );
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            duration: Duration(seconds: 3),
                            content: Text('无法打开链接，请稍后重试'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.code, size: 18),
                    label: const Text('GitHub 仓库'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _InfoRow(label: '应用版本', value: appVersion),
                  _InfoRow(
                    label: 'Mihomo 内核',
                    value: status.coreAvailable ? status.coreVersion : '不可用',
                  ),
                  _InfoRow(label: '运行状态', value: _stateLabel(status.state.name)),
                  _InfoRow(label: '工作模式', value: status.mode.label),
                  FutureBuilder<int>(
                    future: ref.read(bridgeProvider).proxyPort(),
                    builder: (context, snapshot) {
                      final port = snapshot.data ?? 0;
                      return _InfoRow(
                        label: '本地代理端口',
                        value: port > 0 ? '127.0.0.1:$port' : '未连接',
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (!Platform.isWindows) const UpdateSettingsCard(),
        ],
      ),
    );
  }

  static String _stateLabel(String state) {
    switch (state) {
      case 'running':
        return '已连接';
      case 'starting':
        return '正在连接';
      case 'stopping':
        return '正在断开';
      case 'error':
        return '异常';
      default:
        return '未连接';
    }
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}
