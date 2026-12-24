import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'services/app_paths.dart';
import 'services/system_fonts.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await configurePortableStorage();
  await UserFontService.initialize();
  runApp(const ProviderScope(child: NierApp()));
}
