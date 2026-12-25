import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/app_paths.dart';
import 'services/single_instance.dart';
import 'services/system_fonts.dart';
import 'services/windows_integration.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!await SingleInstanceGuard.ensureSingleInstance()) {
    exit(0);
  }
  await configurePortableStorage();
  await UserFontService.initialize();
  runApp(
    ProviderScope(
      overrides: [appLaunchArgumentsProvider.overrideWithValue(args)],
      child: const NierApp(),
    ),
  );
}
