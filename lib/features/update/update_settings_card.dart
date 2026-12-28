import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/apk_installer.dart';
import '../../services/app_update_service.dart';
import 'app_update_controller.dart';
import 'app_update_state.dart';

/// 应用更新设置卡片，可直接嵌入任意设置页。
///
/// Android 端不会在应用内拉起系统安装器（未修改 AndroidManifest /
/// 未使用 FileProvider），下载完成后引导用户打开 Release 页面手动安装。
class UpdateSettingsCard extends ConsumerWidget {
  const UpdateSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(appUpdateControllerProvider);
    final service = ref.watch(appUpdateServiceProvider);
    final versionAsync = ref.watch(appVersionProvider);
    final controller = ref.read(appUpdateControllerProvider.notifier);

    final configured = service.isConfigured;
    final currentVersion =
        state.currentVersion ?? versionAsync.valueOrNull ?? '未知';
    final showNotes = state.release != null && state.releaseNotes.isNotEmpty;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.system_update_alt_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('应用更新', style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _InfoRow(label: '当前版本', value: currentVersion),
            if (state.latestVersion != null)
              _InfoRow(label: '最新版本', value: state.latestVersion!),
            if (state.assetName != null)
              _InfoRow(label: '安装包', value: state.assetName!),
            const SizedBox(height: 4),
            if (!configured)
              const _UpdateHint(
                icon: Icons.link_off_outlined,
                title: '更新源未配置',
                detail:
                    '需要为 GithubAppUpdateService 传入 GitHub owner / repo 后才能检查更新。',
                isError: false,
              )
            else if (state.status == AppUpdateStatus.error)
              _UpdateHint(
                icon: Icons.error_outline,
                title: state.error ?? '更新失败',
                isError: true,
              )
            else ...[
              Text(
                _statusText(state),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (state.error != null) ...[
                const SizedBox(height: 10),
                _UpdateHint(
                  icon: Icons.error_outline,
                  title: state.error!,
                  isError: true,
                ),
              ],
              if (state.status == AppUpdateStatus.available &&
                  state.release != null &&
                  !(Platform.isWindows
                      ? state.release!.hasWindowsSetup
                      : state.release!.hasAndroidApk)) ...[
                const SizedBox(height: 10),
                _UpdateHint(
                  icon: Platform.isWindows
                      ? Icons.desktop_windows_outlined
                      : Icons.android_outlined,
                  title: Platform.isWindows
                      ? '该版本没有可用的 Windows 安装包'
                      : '该版本没有可用的 Android APK',
                  detail: '可打开 Release 页面查看全部资产。',
                ),
              ],
            ],
            if (state.status == AppUpdateStatus.downloading) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(value: state.downloadProgress),
              ),
              const SizedBox(height: 6),
              Text(
                '${state.downloadPercent == null ? '正在下载' : '${state.downloadPercent}%'}'
                ' · ${state.downloadSizeLabel}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (showNotes) ...[
              const SizedBox(height: 12),
              Text('更新日志', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.5,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  state.releaseNotes,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                ),
              ),
            ],
            if (state.status == AppUpdateStatus.ready &&
                state.filePath != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            Platform.isWindows
                                ? '下载完成，点击「立即安装」启动安装向导'
                                : '下载完成，可打开 Release 页面手动安装',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text('保存路径', style: theme.textTheme.labelSmall),
                    const SizedBox(height: 2),
                    SelectableText(
                      state.filePath!,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  key: const ValueKey('update-check-button'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(156, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: configured && !state.isBusy
                      ? () => controller.checkForUpdate(userInitiated: true)
                      : null,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(state.isChecking ? '检查中…' : '检查更新'),
                ),
                if (state.isBusy)
                  OutlinedButton.icon(
                    key: const ValueKey('update-cancel-button'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(156, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: controller.cancel,
                    icon: const Icon(Icons.close, size: 18),
                    label: Text(state.isDownloading ? '取消下载' : '取消检查'),
                  ),
                if (configured &&
                    state.release != null &&
                    state.assetName != null &&
                    state.status != AppUpdateStatus.ready)
                  FilledButton.icon(
                    key: const ValueKey('update-download-button'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(156, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: state.isBusy
                        ? null
                        : () => _downloadAndPrompt(context, ref),
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: Text(Platform.isWindows ? '下载安装包' : '下载 APK'),
                  ),
                if (state.release != null)
                  OutlinedButton.icon(
                    key: const ValueKey('update-open-release-button'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(156, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => controller.openReleasePage(),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('打开 Release 页面'),
                  ),
                if (state.filePath != null)
                  FilledButton.icon(
                    key: const ValueKey('update-install-button'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(156, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: state.isBusy ? null : () => _install(context, ref),
                    icon: const Icon(Icons.install_desktop_outlined, size: 18),
                    label: const Text('立即安装'),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('update-clear-cache-button'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(156, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: state.isBusy
                      ? null
                      : () async {
                          final removed = await controller.clearCachedDownloads();
                          if (!context.mounted) {
                            return;
                          }
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              duration: const Duration(seconds: 3),
                              content: Text(
                                removed == 0
                                    ? '没有可清理的安装包缓存'
                                    : '已清理 $removed 个安装包缓存',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('清理安装包缓存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadAndPrompt(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(appUpdateControllerProvider.notifier);
    await controller.downloadUpdate();
    if (!context.mounted) return;
    final state = ref.read(appUpdateControllerProvider);
    if (state.status != AppUpdateStatus.ready || state.filePath == null) {
      return;
    }
    final installNow = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('下载完成'),
        content: const Text('安装包已下载完成，是否立即安装新版本？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('稍后')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('立即安装')),
        ],
      ),
    );
    if (installNow == true && context.mounted) {
      await _install(context, ref);
    }
  }

  Future<void> _install(BuildContext context, WidgetRef ref) async {
    final path = ref.read(appUpdateControllerProvider).filePath;
    if (path == null || path.isEmpty) {
      _snack(context, '安装包不存在，请重新下载');
      return;
    }
    if (Platform.isWindows) {
      final file = File(path);
      if (!await file.exists()) {
        if (context.mounted) {
          _snack(context, '安装包不存在，请重新下载');
        }
        return;
      }
      try {
        await Process.start(path, const [], mode: ProcessStartMode.detached);
      } catch (_) {
        if (context.mounted) {
          _snack(context, '无法启动安装程序，请稍后重试');
        }
      }
      return;
    }
    final installer = ref.read(apkInstallerProvider);
    final result = await installer.install(path);
    if (!context.mounted) return;
    if (result == ApkInstallStatus.permissionRequired) {
      final goSettings = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('需要安装权限'),
          content: const Text('请允许「Nier」安装未知应用，然后返回本页面再次点击「立即安装」。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('去设置')),
          ],
        ),
      );
      if (goSettings == true) {
        await installer.openInstallPermissionSettings();
      }
      return;
    }
    if (result == ApkInstallStatus.failed) {
      _snack(context, '无法启动系统安装器，请稍后重试');
    }
  }

  void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(seconds: 3), content: Text(message)),
    );
  }

  String _statusText(AppUpdateState state) {
    return switch (state.status) {
      AppUpdateStatus.idle => '尚未检查更新',
      AppUpdateStatus.checking => '正在检查更新…',
      AppUpdateStatus.upToDate => '已是最新版本',
      AppUpdateStatus.available => '发现新版本 ${state.latestVersion ?? ''}',
      AppUpdateStatus.downloading => '正在下载安装包…',
      AppUpdateStatus.ready => '安装包已下载完成',
      AppUpdateStatus.error => '检查更新失败',
    };
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}

class _UpdateHint extends StatelessWidget {
  const _UpdateHint({
    required this.icon,
    required this.title,
    this.detail,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isError
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color:
            (isError
                    ? theme.colorScheme.errorContainer
                    : theme.colorScheme.surfaceContainerHighest)
                .withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodySmall?.copyWith(color: color),
                ),
                if (detail != null && detail!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
