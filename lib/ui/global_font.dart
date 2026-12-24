import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/font_size_settings.dart';
import '../theme_system/app_theme.dart';
import '../theme_system/theme_controller.dart';

/// 把用户选择的字体与全局字体大小注入到整棵界面树的默认文字样式。
///
/// [ThemeData.fontFamily] 已经覆盖大部分 Material 组件；这里再包一层
/// DefaultTextStyle，保证自定义 Widget、Overlay、对话框等同样继承同一字体。
class NierGlobalFont extends ConsumerWidget {
  const NierGlobalFont({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(themeSettingsProvider);
    final fontScale = ref.watch(fontSizeSettingsProvider);
    final family = resolveNierFontFamily(settings);
    final fallback = nierFontFallback();
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(fontScale),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontFamily: family,
          fontFamilyFallback: fallback,
        ),
        child: child,
      ),
    );
  }
}
