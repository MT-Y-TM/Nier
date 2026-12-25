import 'package:material_ui/material_ui.dart';

import '../../theme_system/theme_system.dart';
import '../../ui/app_layout.dart';
import '../../ui/fancy_motion.dart';

/// 主题与外观二级页面：将亮暗模式、液态玻璃、字体、背景设置、控件圆角
/// 拆分为 5 张独立卡片，直接在同一页面自上而下展示。
class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  static const _sections = [
    ThemeSettingsSection.brightness,
    ThemeSettingsSection.glass,
    ThemeSettingsSection.font,
    ThemeSettingsSection.background,
    ThemeSettingsSection.radius,
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('主题与外观')),
      body: ListView(
        padding: AppLayout.pagePadding(context, top: 12, bottom: 32),
        children: [
          for (var i = 0; i < _sections.length; i++) ...[
            FancyReveal(
              index: i,
              child: ThemeSettingsCard(section: _sections[i]),
            ),
            if (i < _sections.length - 1) const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}
