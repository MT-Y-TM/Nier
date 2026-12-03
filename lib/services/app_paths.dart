import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

/// 应用数据目录。
///
/// Windows 绿色版将所有配置放到 exe 同级的 `data/` 下；
/// 其它平台继续使用 path_provider 的 Application Support 目录。
Future<Directory> appSupportDirectory() async {
  if (!Platform.isWindows) {
    return getApplicationSupportDirectory();
  }
  final exeDir = File(Platform.resolvedExecutable).parent;
  final dir = Directory(p.join(exeDir.path, 'data'));
  await dir.create(recursive: true);
  return dir;
}

/// 让 shared_preferences 也写入便携 `data/` 目录。
///
/// 需要在 runApp 前调用，确保第一次读取偏好时已经使用便携目录。
Future<void> configurePortableStorage() async {
  if (!Platform.isWindows) return;
  // 某些平台在 main 之前还没有注册 SharedPreferencesWindows，
  // 这里直接使用 Windows 实现并固定 path provider。
  final store = SharedPreferencesWindows();
  // ignore: invalid_use_of_visible_for_testing_member
  store.pathProvider = _PortablePathProvider();
  SharedPreferencesStorePlatform.instance = store;
}

class _PortablePathProvider extends PathProviderWindows {
  @override
  Future<String?> getApplicationSupportPath() async {
    return (await appSupportDirectory()).path;
  }
}
