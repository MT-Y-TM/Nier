import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/shell/main_shell.dart';
import 'theme/app_theme.dart';

class NierApp extends ConsumerWidget {
  const NierApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Nier',
      debugShowCheckedModeBanner: false,
      theme: buildNierTheme(Brightness.light),
      darkTheme: buildNierTheme(Brightness.dark),
      themeMode: ThemeMode.dark,
      home: const MainShell(),
    );
  }
}
