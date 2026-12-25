import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';
import '../update/app_update_controller.dart';

/// 开源许可与协议说明页。
class LicensesPage extends ConsumerWidget {
  const LicensesPage({super.key});

  static const _directDeps = <(String, String, String)>[
    ('flutter / flutter_localizations', 'BSD-3-Clause', 'UI 框架与国际化'),
    ('flutter_riverpod', 'MIT', '状态管理'),
    ('shared_preferences / path_provider / path', 'BSD-3-Clause', '本地存储与路径'),
    ('http', 'BSD-3-Clause', '网络请求（订阅/更新/资源下载）'),
    ('yaml / yaml_edit', 'MIT', 'YAML 配置解析与覆写合并'),
    ('flex_color_picker', 'BSD-3-Clause', '主题配色选择器'),
    ('file_picker', 'MIT', '本地文件选择（背景/字体）'),
    ('kyant_glass（third_party）', 'Apache-2.0', '液态玻璃 shader（保留 NOTICE 声明）'),
    ('flutter_smooth_wheel_scroll', 'MIT', '桌面端平滑滚轮滚动'),
    ('package_info_plus / url_launcher', 'BSD-3-Clause', '版本读取与外链打开'),
    ('open_filex', 'BSD-3-Clause', 'Android APK 拉起安装'),
    ('window_manager / tray_manager / launch_at_startup', 'MIT', 'Windows 窗口、托盘与开机自启'),
    ('cupertino_icons', 'MIT', '图标资源'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final appVersion = ref.watch(appVersionProvider).valueOrNull ?? '—';

    return Scaffold(
      appBar: AppBar(title: const Text('开源许可与协议')),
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
                        Icon(Icons.gavel_outlined, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Text(
                          '本项目协议：GPL-3.0',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Nier 内嵌并分发了以 GPL-3.0 许可发布的 mihomo 内核。根据 GPL-3.0 的传染性与兼容要求，Nier 整体以 GNU General Public License v3.0（GPL-3.0）发布。',
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '分发本项目或其修改版本时需满足：\n'
                      '1. 保留原始版权声明、根目录 LICENSE 与 NOTICE 文件；\n'
                      '2. 分发二进制安装包时，需提供对应的完整源代码；\n'
                      '3. 若修改了代码，需明确标注修改内容并继续使用 GPL-3.0 或兼容协议。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(156, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => showLicensePage(
                            context: context,
                            applicationName: 'Nier',
                            applicationVersion: 'v$appVersion',
                            applicationLegalese: 'Licensed under GNU GPL v3.0',
                          ),
                          icon: const Icon(Icons.article_outlined, size: 18),
                          label: const Text('查看完整许可证'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(156, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _openUrl(
                            context,
                            'https://www.gnu.org/licenses/gpl-3.0.html',
                          ),
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('GPL-3.0 原文'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 1,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.shield_outlined, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Text(
                          '附加声明：MITNC-1.1',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '仓库根目录同时附带 LICENSE-MITNC（MIT + No Capture License，MITNC-1.1），用于对本项目原创代码、文档与资源附加反闭源抓取/训练限制；包含 mihomo 的整体分发仍遵循 GPL-3.0。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(156, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _openUrl(
                        context,
                        'https://github.com/the-shop/mitnc',
                      ),
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('MITNC-1.1 仓库'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 2,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.memory, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Text(
                          '核心组件',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _DepRow(
                      name: 'mihomo (v1.19.34)',
                      license: 'GPL-3.0',
                      note: '内嵌代理内核（Android libniercore.so / Windows mihomo.exe）；Go 间接依赖见 android/app/src/main/golang/go.mod。',
                    ),
                    const Divider(height: 20),
                    _DepRow(
                      name: 'kyant_glass',
                      license: 'Apache-2.0',
                      note: '源自 AndroidLiquidGlass / liquid-glass-flutter，与 GPL-3.0 兼容；完整署名见 third_party/kyant_glass/NOTICE。',
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FancyReveal(
            index: 3,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.widgets_outlined, color: theme.colorScheme.primary),
                        const SizedBox(width: 10),
                        Text(
                          '主要 Flutter / Dart 依赖',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < _directDeps.length; i++) ...[
                      if (i > 0) const Divider(height: 16),
                      _DepRow(
                        name: _directDeps[i].$1,
                        license: _directDeps[i].$2,
                        note: _directDeps[i].$3,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openUrl(BuildContext context, String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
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
  }
}

class _DepRow extends StatelessWidget {
  const _DepRow({
    required this.name,
    required this.license,
    required this.note,
  });

  final String name;
  final String license;
  final String note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                license,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          note,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}
