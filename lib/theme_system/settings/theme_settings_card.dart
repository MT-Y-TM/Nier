import 'dart:io';

import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_theme_settings.dart';
import '../glass_input.dart';
import '../liquid_glass_settings.dart';
import '../theme_asset_service.dart';
import '../theme_controller.dart';
import 'background_image_editor_page.dart';
import 'liquid_glass_controls.dart';

/// 主题设置卡片，可直接嵌入任意设置页。
class ThemeSettingsCard extends ConsumerWidget {
  const ThemeSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      const _ThemeSettingsCardBody();
}

class _ThemeSettingsCardBody extends ConsumerStatefulWidget {
  const _ThemeSettingsCardBody();

  @override
  ConsumerState<_ThemeSettingsCardBody> createState() =>
      _ThemeSettingsCardBodyState();
}

class _ThemeSettingsCardBodyState
    extends ConsumerState<_ThemeSettingsCardBody> {
  bool _busy = false;
  double? _radiusPreview;

  bool get enabled => !_busy;

  /// 常用字体候选；系统未安装时由 Flutter 静默回退。
  static const _fontOptions = <String>[
    'Roboto',
    'Noto Sans SC',
    'Noto Serif SC',
    'Source Han Sans SC',
    'HarmonyOS Sans SC',
  ];

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(themeSettingsProvider);
    final mode = ref.watch(themeModeProvider);
    final followWallpaper = ref.watch(followWallpaperBrightnessProvider);
    final selectedMode = followWallpaper ? themeModeWallpaperValue : mode.name;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.palette_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('主题设置', style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('亮暗模式', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            // 窄屏下允许横向滚动，避免分段按钮溢出。
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<String>(
                key: const ValueKey('theme-brightness-mode'),
                segments: const [
                  ButtonSegment(
                    value: 'system',
                    label: Text('跟随系统'),
                    icon: Icon(Icons.brightness_auto_outlined),
                  ),
                  ButtonSegment(
                    value: 'light',
                    label: Text('浅色'),
                    icon: Icon(Icons.light_mode_outlined),
                  ),
                  ButtonSegment(
                    value: 'dark',
                    label: Text('深色'),
                    icon: Icon(Icons.dark_mode_outlined),
                  ),
                  ButtonSegment(
                    value: themeModeWallpaperValue,
                    label: Text('跟随壁纸'),
                    icon: Icon(Icons.wallpaper_outlined),
                  ),
                ],
                selected: {selectedMode},
                onSelectionChanged: enabled
                    ? (values) => _run(() {
                        final notifier = ref.read(
                          themeSettingsProvider.notifier,
                        );
                        final chosen = values.single;
                        if (chosen == themeModeWallpaperValue) {
                          return notifier.setFollowWallpaper();
                        }
                        return notifier.setBrightnessMode(
                          themeModeFromStorage(chosen),
                        );
                      })
                    : null,
              ),
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              key: const ValueKey('theme-liquid-glass-inputs'),
              contentPadding: EdgeInsets.zero,
              title: const Text('液态玻璃输入框'),
              value: settings.liquidGlassInputsEnabled,
              onChanged: enabled
                  ? (value) => _run(
                      () => ref
                          .read(themeSettingsProvider.notifier)
                          .update(
                            (current) => current.copyWith(
                              liquidGlassInputsEnabled: value,
                            ),
                          ),
                    )
                  : null,
            ),
            if (settings.liquidGlassInputsEnabled)
              LiquidGlassControls(
                settings: settings,
                enabled: enabled,
                onSave: (parameter, value) => _run(
                  () => ref
                      .read(themeSettingsProvider.notifier)
                      .update(
                        (current) => current.copyWith(
                          liquidGlassSettings: current.liquidGlassSettings
                              .withValue(parameter, value),
                        ),
                      ),
                ),
                onReset: () => _run(
                  () => ref
                      .read(themeSettingsProvider.notifier)
                      .update(
                        (current) => current.copyWith(
                          liquidGlassSettings: const LiquidGlassSettings(),
                        ),
                      ),
                ),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              // 字体变化（含自定义输入）后重建，保证下拉框显示最新值。
              key: ValueKey('theme-font-family-${settings.fontFamily ?? ''}'),
              initialValue: _fontValue(settings.fontFamily),
              decoration: const InputDecoration(labelText: '字体'),
              items: [
                const DropdownMenuItem(value: '', child: Text('系统默认')),
                for (final font in _fontOptions)
                  DropdownMenuItem(value: font, child: Text(font)),
                if (settings.fontFamily != null &&
                    settings.fontFamily!.isNotEmpty &&
                    !_fontOptions.contains(settings.fontFamily))
                  DropdownMenuItem(
                    value: settings.fontFamily,
                    child: Text(settings.fontFamily!),
                  ),
              ],
              onChanged: enabled
                  ? (value) => _run(
                      () => ref
                          .read(themeSettingsProvider.notifier)
                          .update(
                            (current) => current.copyWith(
                              fontFamily: value == null || value.isEmpty
                                  ? null
                                  : value,
                            ),
                          ),
                    )
                  : null,
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const ValueKey('theme-custom-font'),
                onPressed: enabled ? () => _editCustomFont(settings) : null,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('自定义字体'),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: enabled
                      ? () => _pickColor(
                          context,
                          '主色',
                          Color(settings.seedColorValue),
                          (current, color) => current.copyWith(
                            seedColorValue: color.toARGB32(),
                          ),
                        )
                      : null,
                  icon: _ColorSwatch(color: Color(settings.seedColorValue)),
                  label: const Text('主色'),
                ),
                OutlinedButton.icon(
                  onPressed: enabled
                      ? () => _pickColor(
                          context,
                          '纯色背景',
                          Color(settings.solidBackgroundColorValue),
                          (current, color) => current.copyWith(
                            backgroundMode: ThemeBackgroundMode.solid,
                            solidBackgroundColorValue: color.toARGB32(),
                          ),
                        )
                      : null,
                  icon: _ColorSwatch(
                    color: Color(settings.solidBackgroundColorValue),
                  ),
                  label: const Text('纯色背景'),
                ),
                OutlinedButton.icon(
                  onPressed: enabled
                      ? () => _editBackgroundImage(context)
                      : null,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('图片背景'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('控件圆角：${(_radiusPreview ?? settings.cornerRadius).round()}'),
            Slider(
              key: const ValueKey('theme-radius'),
              value: _radiusPreview ?? settings.cornerRadius,
              min: 0,
              max: 32,
              divisions: 32,
              onChanged: enabled
                  ? (value) => setState(() => _radiusPreview = value)
                  : null,
              onChangeEnd: enabled
                  ? (value) async {
                      await _run(
                        () => ref
                            .read(themeSettingsProvider.notifier)
                            .update(
                              (current) =>
                                  current.copyWith(cornerRadius: value),
                            ),
                      );
                      if (mounted) setState(() => _radiusPreview = null);
                    }
                  : null,
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<ThemeBackgroundMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeBackgroundMode.solid,
                    label: Text('纯色'),
                    icon: Icon(Icons.format_color_fill_outlined),
                  ),
                  ButtonSegment(
                    value: ThemeBackgroundMode.gradient,
                    label: Text('渐变'),
                    icon: Icon(Icons.gradient_outlined),
                  ),
                  ButtonSegment(
                    value: ThemeBackgroundMode.image,
                    label: Text('图片'),
                    icon: Icon(Icons.image_outlined),
                  ),
                ],
                selected: {settings.backgroundMode},
                onSelectionChanged: enabled
                    ? (values) => _run(
                        () => ref
                            .read(themeSettingsProvider.notifier)
                            .update(
                              (current) => current.copyWith(
                                backgroundMode: values.single,
                              ),
                            ),
                      )
                    : null,
              ),
            ),
            if (settings.backgroundMode == ThemeBackgroundMode.gradient) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: enabled
                        ? () => _pickColor(
                            context,
                            '渐变起点',
                            Color(settings.gradientStartColorValue),
                            (current, color) => current.copyWith(
                              gradientStartColorValue: color.toARGB32(),
                            ),
                          )
                        : null,
                    icon: _ColorSwatch(
                      color: Color(settings.gradientStartColorValue),
                    ),
                    label: const Text('渐变起点'),
                  ),
                  OutlinedButton.icon(
                    onPressed: enabled
                        ? () => _pickColor(
                            context,
                            '渐变终点',
                            Color(settings.gradientEndColorValue),
                            (current, color) => current.copyWith(
                              gradientEndColorValue: color.toARGB32(),
                            ),
                          )
                        : null,
                    icon: _ColorSwatch(
                      color: Color(settings.gradientEndColorValue),
                    ),
                    label: const Text('渐变终点'),
                  ),
                ],
              ),
            ],
            if (settings.backgroundMode == ThemeBackgroundMode.image) ...[
              if (settings.backgroundImagePath != null)
                TextButton.icon(
                  onPressed: enabled ? _editCurrentImage : null,
                  icon: const Icon(Icons.crop_rotate),
                  label: const Text('编辑背景图片'),
                ),
              const SizedBox(height: 12),
              Text(
                settings.backgroundImagePath == null ? '还没有选择背景图片' : '背景图片已设置',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (settings.backgroundImageHistory.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('最近使用的背景', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              SizedBox(
                height: 100,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: settings.backgroundImageHistory.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final preset = settings.backgroundImageHistory[index];
                    final selected =
                        settings.backgroundMode == ThemeBackgroundMode.image &&
                        settings.backgroundImagePath == preset.path;
                    final label = selected ? '当前背景' : '使用最近背景 ${index + 1}';
                    return Semantics(
                      selected: selected,
                      button: true,
                      label: label,
                      child: Tooltip(
                        message: label,
                        child: InkWell(
                          key: ValueKey('recent-background-${preset.path}'),
                          onTap: enabled ? () => _restoreImage(preset) : null,
                          onLongPress: enabled
                              ? () => _removeRecentImage(preset)
                              : null,
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 96,
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                width: selected ? 3 : 1,
                                color: selected
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outlineVariant,
                              ),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    File(preset.path),
                                    fit: BoxFit.cover,
                                    cacheWidth: 240,
                                    errorBuilder: (_, _, _) => const Center(
                                      child: Icon(Icons.broken_image_outlined),
                                    ),
                                  ),
                                  if (selected)
                                    const Align(
                                      alignment: Alignment.bottomRight,
                                      child: Icon(
                                        Icons.check_circle,
                                        color: Colors.white,
                                        shadows: [
                                          Shadow(
                                            blurRadius: 4,
                                            color: Colors.black,
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _fontValue(String? fontFamily) =>
      fontFamily == null || fontFamily.isEmpty ? '' : fontFamily;

  Future<void> _editCustomFont(AppThemeSettings settings) async {
    final controller = TextEditingController(text: settings.fontFamily ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('自定义字体'),
        content: GlassTextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '字体名称',
            hintText: '例如 Noto Sans SC',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    final trimmed = value.trim();
    await _run(
      () => ref
          .read(themeSettingsProvider.notifier)
          .update(
            (current) =>
                current.copyWith(fontFamily: trimmed.isEmpty ? null : trimmed),
          ),
    );
  }

  Future<void> _pickColor(
    BuildContext context,
    String title,
    Color initial,
    AppThemeSettings Function(AppThemeSettings current, Color color) builder,
  ) async {
    Color selected = initial;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: ColorPicker(
            color: selected,
            onColorChanged: (color) => selected = color,
            pickersEnabled: const {
              ColorPickerType.primary: true,
              ColorPickerType.accent: true,
              ColorPickerType.wheel: true,
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        () => ref
            .read(themeSettingsProvider.notifier)
            .update((current) => builder(current, selected)),
      );
    }
  }

  Future<void> _editBackgroundImage(BuildContext context) async {
    await _run(() async {
      final service = ref.read(themeAssetServiceProvider);
      final copiedPath = await service.pickAndCopyBackgroundImage();
      if (copiedPath == null) return;
      var saved = false;
      try {
        if (!context.mounted) return;
        final edited = await Navigator.of(context).push<AppThemeSettings>(
          MaterialPageRoute(
            builder: (_) => BackgroundImageEditorPage(
              initial: ref
                  .read(themeSettingsProvider)
                  .copyWith(
                    backgroundMode: ThemeBackgroundMode.image,
                    backgroundImagePath: copiedPath,
                    imageScale: 1,
                    imageOffsetX: 0,
                    imageOffsetY: 0,
                    imageRotationQuarterTurns: 0,
                    imageRotationDegrees: 0,
                  ),
            ),
          ),
        );
        if (edited == null || !mounted) return;
        await ref
            .read(themeSettingsProvider.notifier)
            .update(BackgroundImagePreset.fromTheme(edited).applyTo);
        saved = true;
      } finally {
        if (!saved) await service.deleteBackgroundImage(copiedPath);
      }
    });
  }

  Future<void> _restoreImage(BackgroundImagePreset preset) => _run(() async {
    if (!await File(preset.path).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('这张图片已不可用，请重新选择。'),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }
    if (!mounted) return;
    await ref.read(themeSettingsProvider.notifier).update(preset.applyTo);
  });

  Future<void> _removeRecentImage(BackgroundImagePreset preset) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除最近使用的背景？'),
        content: const Text('这张图片会从最近使用列表中移除，当前正在使用的背景不会改变。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _run(() async {
      final current = ref.read(themeSettingsProvider);
      await ref
          .read(themeSettingsProvider.notifier)
          .removeRecentBackground(preset.path);
      // 保留正在渲染的壁纸；其余私有副本已无法从历史中访问，可以删除。
      if (preset.path != current.backgroundImagePath) {
        await ref
            .read(themeAssetServiceProvider)
            .deleteBackgroundImage(preset.path);
      }
    });
  }

  Future<void> _editCurrentImage() => _run(() async {
    final current = ref.read(themeSettingsProvider);
    final edited = await Navigator.of(context).push<AppThemeSettings>(
      MaterialPageRoute(
        builder: (_) => BackgroundImageEditorPage(initial: current),
      ),
    );
    if (edited == null || !mounted) return;
    await ref
        .read(themeSettingsProvider.notifier)
        .update(BackgroundImagePreset.fromTheme(edited).applyTo);
  });

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('主题保存失败，已保留原背景，请重试。'),
            duration: Duration(seconds: 3),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
    );
  }
}
