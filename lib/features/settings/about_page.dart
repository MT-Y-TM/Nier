import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../../ui/smooth_scroll.dart';
import '../easter_egg/easter_egg.dart';
import '../update/app_update_controller.dart';
import '../update/update_settings_card.dart';
import 'licenses_page.dart';

/// 关于页面：应用版本与说明。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final appVersion = ref.watch(appVersionProvider).valueOrNull ?? '—';

    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: AppLayout.pagePadding(context, bottom: 32),
        children: [
          FancyReveal(
            index: 0,
            child: Card(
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
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    'Nier',
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const Spacer(),
                                  Text(
                                    'v$appVersion',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                Platform.isWindows
                                    ? 'Windows 代理客户端'
                                    : 'Android 代理客户端',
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
          ),
          const SizedBox(height: 14),
          const FancyReveal(index: 1, child: UpdateSettingsCard()),
          const SizedBox(height: 12),
          FancyReveal(
            index: 2,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(
                  Icons.gavel_outlined,
                  color: theme.colorScheme.primary,
                ),
                title: const Text('开源许可与协议'),
                subtitle: const Text('GPL-3.0 协议说明与依赖清单'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SmoothScrollScope(
                      child: LicensesPage(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
