import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 主题背景图片的挑选与存储。
abstract class ThemeAssetService {
  /// 让用户选择一张图片并复制到应用私有目录，返回新路径。
  Future<String?> pickAndCopyBackgroundImage({String? oldPath});

  /// 删除应用私有目录中的背景图片；目录外路径不会被删除。
  Future<void> deleteBackgroundImage(String? path);
}

/// 默认实现：file_picker 选图，复制到应用支持目录下的 theme_backgrounds。
class LocalThemeAssetService implements ThemeAssetService {
  LocalThemeAssetService({
    Future<Directory> Function()? supportDirectory,
    Future<String?> Function()? imagePicker,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _imagePicker = imagePicker ?? _pickImage;

  final Future<Directory> Function() _supportDirectory;
  final Future<String?> Function() _imagePicker;
  static const _folderName = 'theme_backgrounds';

  static Future<String?> _pickImage() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    return result?.files.single.path;
  }

  @override
  Future<String?> pickAndCopyBackgroundImage({String? oldPath}) async {
    final sourcePath = await _imagePicker();
    if (sourcePath == null || sourcePath.isEmpty) {
      return null;
    }

    final directory = await _backgroundDirectory();
    final extension = p.extension(sourcePath).isEmpty
        ? '.image'
        : p.extension(sourcePath);
    final target = File(
      p.join(
        directory.path,
        'background_${DateTime.now().microsecondsSinceEpoch}$extension',
      ),
    );
    await File(sourcePath).copy(target.path);
    return target.path;
  }

  @override
  Future<void> deleteBackgroundImage(String? path) async {
    if (path == null || path.isEmpty) {
      return;
    }
    // 只删除复制进私有目录的草稿；导入的 JSON 可能包含目录外路径。
    final directory = await _backgroundDirectory();
    if (!p.equals(p.dirname(p.absolute(path)), p.absolute(directory.path))) {
      return;
    }
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<Directory> _backgroundDirectory() async {
    final base = await _supportDirectory();
    final directory = Directory(p.join(base.path, _folderName));
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }
}

/// 背景图片服务，默认可用；测试时可通过 override 替换。
final themeAssetServiceProvider = Provider<ThemeAssetService>(
  (ref) => LocalThemeAssetService(),
);
