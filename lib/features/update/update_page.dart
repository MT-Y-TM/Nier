import 'package:material_ui/material_ui.dart';

import '../../ui/app_layout.dart';
import 'update_settings_card.dart';

/// 应用更新二级页面：直接复用 [UpdateSettingsCard]。
class UpdatePage extends StatelessWidget {
  const UpdatePage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('应用更新')),
      body: ListView(
        padding: AppLayout.pagePadding(context, top: 8),
        children: [
          const UpdateSettingsCard(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
            child: Text(
              'Nier 不会在应用内直接调用系统安装器。下载完成后，'
              '可在文件管理器中打开缓存目录里的 APK，或点击「打开 Release 页面」'
              '从浏览器手动下载安装。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
