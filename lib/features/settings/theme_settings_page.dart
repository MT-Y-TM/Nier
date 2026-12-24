import 'package:material_ui/material_ui.dart';

import '../../ui/app_layout.dart';

import '../../theme_system/theme_system.dart';

/// 主题与外观二级页面（迁移自 next_ddl 的交互方式）。
class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('主题与外观')),
      body: ListView(
        padding: AppLayout.pagePadding(context, top: 12, bottom: 32),
        children: const [ThemeSettingsCard()],
      ),
    );
  }
}
