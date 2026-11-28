import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/shell/main_shell.dart';
import 'theme_system/theme_system.dart';

class NierApp extends ConsumerWidget {
  const NierApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(themeSettingsProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'Nier',
      debugShowCheckedModeBanner: false,
      theme: buildNierTheme(Brightness.light, settings),
      darkTheme: buildNierTheme(Brightness.dark, settings),
      themeMode: themeMode,
      builder: (context, child) => NierThemeAppShell(
        child: child ?? const SizedBox.shrink(),
      ),
      home: const MainShell(),
    );
  }
}
