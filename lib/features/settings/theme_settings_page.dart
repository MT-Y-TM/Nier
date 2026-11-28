import 'package:flutter/material.dart';

import '../../theme_system/theme_system.dart';

/// 主题与外观二级页面（迁移自 next_ddl 的交互方式）。
class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('主题与外观')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: const [ThemeSettingsCard()],
      ),
    );
  }
}
