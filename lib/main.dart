import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'services/app_paths.dart';
import 'services/kernel_settings.dart';
import 'services/single_instance.dart';
import 'services/system_fonts.dart';
import 'services/windows_admin.dart';
import 'services/windows_integration.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final isElevatedRelaunch = args.contains(WindowsAdmin.elevatedRelaunchArg);
  final waitPid = WindowsAdmin.parseWaitPid(args);
  if (!await SingleInstanceGuard.ensureSingleInstance(
    waitForPrevious: isElevatedRelaunch,
    waitPid: waitPid,
  )) {
    exit(0);
  }
  await configurePortableStorage();

  // Windows TUN 提权校验：仅当本地记录已开启 TUN 模式时才申请管理员权限；
  // 启动阶段（包括开机自启与手动启动）只要未获得管理员权限，无论提权成功、失败或用户取消，
  // 都不再继续启动当前非提权实例（应用内点击「以管理员身份重启」并取消的流程仍保留当前窗口）。
  // 正常系统代理模式（tunEnabled == false）不检查、不弹 UAC。
  if (Platform.isWindows) {
    final kernelSettings = await kernelSettingsFromPrefs();
    if (kernelSettings.tunEnabled && !await WindowsAdmin.isAdmin()) {
      if (!isElevatedRelaunch) {
        await WindowsAdmin.relaunchElevated(extraArgs: args);
      }
      await SingleInstanceGuard.dispose();
      exit(0);
    }
  }

  await UserFontService.initialize();
  runApp(
    ProviderScope(
      overrides: [appLaunchArgumentsProvider.overrideWithValue(args)],
      child: const NierApp(),
    ),
  );
}
