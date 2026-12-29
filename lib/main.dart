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

  // Windows TUN 兜底自动提权：仅当本地记录已开启 TUN 模式且当前非管理员时自动申请提权重启；
  // 正常系统代理模式（tunEnabled == false）不检查、不弹 UAC。
  if (Platform.isWindows && !isElevatedRelaunch) {
    final kernelSettings = await kernelSettingsFromPrefs();
    if (kernelSettings.tunEnabled && !await WindowsAdmin.isAdmin()) {
      final ok = await WindowsAdmin.relaunchElevated(extraArgs: args);
      if (ok) {
        await SingleInstanceGuard.dispose();
        exit(0);
      }
      // 用户取消 UAC 时不再循环弹窗，继续以普通权限启动以便关闭 TUN 或手动提权。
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
