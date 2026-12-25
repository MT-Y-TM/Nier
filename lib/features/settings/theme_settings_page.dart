import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../theme_system/theme_system.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';

/// 主题与外观二级页面：将亮暗模式、液态玻璃、字体、背景设置、窗口标题栏、控件圆角
/// 拆分为独立卡片，直接在同一页面自上而下展示。
class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final sections = <ThemeSettingsSection>[
      ThemeSettingsSection.brightness,
      ThemeSettingsSection.glass,
      ThemeSettingsSection.font,
      ThemeSettingsSection.background,
      if (Platform.isWindows) ThemeSettingsSection.titleBar,
      ThemeSettingsSection.radius,
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('主题与外观')),
      body: ListView(
        padding: AppLayout.pagePadding(context, top: 12, bottom: 32),
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            FancyReveal(
              index: i,
              child: ThemeSettingsCard(section: sections[i]),
            ),
            if (i < sections.length - 1) const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}
