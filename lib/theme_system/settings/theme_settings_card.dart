import 'dart:async';
import 'dart:io';

import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/easter_egg/mamba_easter_egg.dart';

import '../app_theme_settings.dart';
import '../liquid_glass_settings.dart';
import '../theme_asset_service.dart';
import '../theme_controller.dart';
import '../../services/app_performance_settings.dart';
import '../../services/font_size_settings.dart';
import '../../services/system_fonts.dart';
import 'background_image_editor_page.dart';
import 'font_picker.dart';
import 'liquid_glass_controls.dart';
import 'title_bar_image_editor_page.dart';

/// 主题设置分区：用于在二级页面单独展示某一项设置。
enum ThemeSettingsSection {
  brightness,
  glass,
  font,
  background,
  titleBar,
  radius,
}

/// 主题设置卡片，可直接嵌入任意设置页；传入 [section] 时仅显示对应分区。
class ThemeSettingsCard extends ConsumerWidget {
  const ThemeSettingsCard({this.section, super.key});

  final ThemeSettingsSection? section;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      _ThemeSettingsCardBody(section: section);
}

class _ThemeSettingsCardBody extends ConsumerStatefulWidget {
  const _ThemeSettingsCardBody({this.section});

  final ThemeSettingsSection? section;

  @override
  ConsumerState<_ThemeSettingsCardBody> createState() =>
      _ThemeSettingsCardBodyState();
}

class _ThemeSettingsCardBodyState
    extends ConsumerState<_ThemeSettingsCardBody> {
  bool _busy = false;
  double? _radiusPreview;
  double? _fontScalePreview;

  bool get enabled => !_busy;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(themeSettingsProvider);
    final fontSizes = ref.watch(fontSizeSettingsProvider);
    final mode = ref.watch(themeModeProvider);
    final followWallpaper = ref.watch(followWallpaperBrightnessProvider);
    final selectedMode = followWallpaper ? themeModeWallpaperValue : mode.name;
    final theme = Theme.of(context);
    final section = widget.section;
    bool show(ThemeSettingsSection target) =>
        section == null || section == target;
    final (headerIcon, headerTitle) = switch (section) {
      ThemeSettingsSection.brightness => (
          Icons.brightness_6_outlined,
          '亮暗模式',
        ),
      ThemeSettingsSection.glass => (
          Icons.blur_on_outlined,
          '液态玻璃',
        ),
      ThemeSettingsSection.font => (
          Icons.font_download_outlined,
          '字体',
        ),
      ThemeSettingsSection.background => (
          Icons.wallpaper_outlined,
          '背景设置',
        ),
      ThemeSettingsSection.titleBar => (
          Icons.window_outlined,
          '窗口标题栏',
        ),
      ThemeSettingsSection.radius => (
          Icons.rounded_corner,
          '控件圆角',
        ),
      null => (Icons.palette_outlined, '主题设置'),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(headerIcon),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(headerTitle, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            if (show(ThemeSettingsSection.brightness)) ...[
            const SizedBox(height: 12),
            if (section == null) ...[
              Text('亮暗模式', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
            ],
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
            ],
            if (show(ThemeSettingsSection.glass)) ...[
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
            ],
            if (show(ThemeSettingsSection.font)) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('字体', style: theme.textTheme.labelMedium),
                      const SizedBox(height: 2),
                      Text(
                        _fontLabel(settings.fontFamily),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('theme-font-picker'),
                  onPressed: enabled ? () => _pickFont(settings) : null,
                  icon: const Icon(Icons.font_download_outlined, size: 18),
                  label: const Text('选择字体'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '全局字体大小：${((_fontScalePreview ?? fontSizes) * 100).round()}%',
              style: theme.textTheme.labelMedium,
            ),
            Slider(
              key: const ValueKey('theme-global-font-scale'),
              value: _fontScalePreview ?? fontSizes,
              min: 0.4,
              max: 4,
              divisions: 36,
              label:
                  '${((_fontScalePreview ?? fontSizes) * 100).round()}%',
              onChanged: enabled
                  ? (value) => setState(() => _fontScalePreview = value)
                  : null,
              onChangeEnd: enabled
                  ? (value) async {
                      await ref
                          .read(fontSizeSettingsProvider.notifier)
                          .setScale(value);
                      if (mounted) setState(() => _fontScalePreview = null);
                    }
                  : null,
            ),
            ],
            if (show(ThemeSettingsSection.background)) ...[
            const SizedBox(height: 8),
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
            ],
            if (show(ThemeSettingsSection.radius)) ...[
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
                      if (mounted) {
                        setState(() => _radiusPreview = null);
                        final rounded = value.round();
                        if (MambaEasterEgg.shouldTriggerForRadius(rounded) &&
                            context.mounted) {
                          unawaited(MambaEasterEgg.show(context));
                        }
                      }
                    }
                  : null,
            ),
            ],
            if (show(ThemeSettingsSection.background)) ...[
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
            ],
            if (Platform.isWindows && show(ThemeSettingsSection.titleBar)) ...[
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<TitleBarStyleMode>(
                  segments: const [
                    ButtonSegment(
                      value: TitleBarStyleMode.native,
                      label: Text('原生'),
                    ),
                    ButtonSegment(
                      value: TitleBarStyleMode.transparent,
                      label: Text('透明'),
                    ),
                    ButtonSegment(
                      value: TitleBarStyleMode.solid,
                      label: Text('纯色'),
                    ),
                    ButtonSegment(
                      value: TitleBarStyleMode.gradient,
                      label: Text('渐变'),
                    ),
                    ButtonSegment(
                      value: TitleBarStyleMode.image,
                      label: Text('图片'),
                    ),
                  ],
                  selected: {settings.titleBarStyleMode},
                  onSelectionChanged: enabled
                      ? (values) => _run(
                          () => ref
                              .read(themeSettingsProvider.notifier)
                              .update(
                                (current) => current.copyWith(
                                  titleBarStyleMode: values.single,
                                ),
                              ),
                        )
                      : null,
                ),
              ),
              if (settings.titleBarStyleMode == TitleBarStyleMode.solid) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: enabled
                      ? () => _pickColor(
                          context,
                          '标题栏颜色',
                          Color(settings.titleBarSolidColorValue),
                          (current, color) => current.copyWith(
                            titleBarSolidColorValue: color.toARGB32(),
                          ),
                        )
                      : null,
                  icon: _ColorSwatch(
                    color: Color(settings.titleBarSolidColorValue),
                  ),
                  label: const Text('选择标题栏颜色'),
                ),
              ],
              if (settings.titleBarStyleMode == TitleBarStyleMode.gradient) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: enabled
                          ? () => _pickColor(
                              context,
                              '标题栏渐变起点',
                              Color(settings.titleBarGradientStartColorValue),
                              (current, color) => current.copyWith(
                                titleBarGradientStartColorValue:
                                    color.toARGB32(),
                              ),
                            )
                          : null,
                      icon: _ColorSwatch(
                        color: Color(settings.titleBarGradientStartColorValue),
                      ),
                      label: const Text('渐变起点'),
                    ),
                    OutlinedButton.icon(
                      onPressed: enabled
                          ? () => _pickColor(
                              context,
                              '标题栏渐变终点',
                              Color(settings.titleBarGradientEndColorValue),
                              (current, color) => current.copyWith(
                                titleBarGradientEndColorValue: color.toARGB32(),
                              ),
                            )
                          : null,
                      icon: _ColorSwatch(
                        color: Color(settings.titleBarGradientEndColorValue),
                      ),
                      label: const Text('渐变终点'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '渐变方向：${settings.titleBarGradientAngle.round()}°',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarGradientAngle,
                  min: 0,
                  max: 360,
                  divisions: 36,
                  onChanged: enabled
                      ? (value) => ref
                          .read(themeSettingsProvider.notifier)
                          .update(
                            (current) => current.copyWith(
                              titleBarGradientAngle: value,
                            ),
                          )
                      : null,
                ),
                Text(
                  '过渡位置：${(settings.titleBarGradientStop * 100).round()}%',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarGradientStop,
                  min: 0,
                  max: 1,
                  onChanged: enabled
                      ? (value) => ref
                          .read(themeSettingsProvider.notifier)
                          .update(
                            (current) => current.copyWith(
                              titleBarGradientStop: value,
                            ),
                          )
                      : null,
                ),
                Text(
                  '过渡柔和度：${(settings.titleBarGradientSoftness * 200).round()}%',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarGradientSoftness,
                  min: 0.02,
                  max: 0.5,
                  onChanged: enabled
                      ? (value) => ref
                          .read(themeSettingsProvider.notifier)
                          .update(
                            (current) => current.copyWith(
                              titleBarGradientSoftness: value,
                            ),
                          )
                      : null,
                ),
              ],
              if (settings.titleBarStyleMode == TitleBarStyleMode.image) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: enabled ? _pickTitleBarImage : null,
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('选择标题栏图片'),
                    ),
                    if (settings.titleBarImagePath != null)
                      OutlinedButton.icon(
                        onPressed: enabled ? _editTitleBarImage : null,
                        icon: const Icon(Icons.crop_rotate),
                        label: const Text('预览与编辑'),
                      ),
                    if (settings.titleBarImagePath != null)
                      TextButton(
                        onPressed: enabled
                            ? () => _run(
                                () => ref
                                    .read(themeSettingsProvider.notifier)
                                    .update(
                                      (current) => current.copyWith(
                                        titleBarImagePath: null,
                                      ),
                                    ),
                              )
                            : null,
                        child: const Text('清除图片'),
                      ),
                  ],
                ),
              ],
              if (settings.titleBarStyleMode.isCustom) ...[
                const SizedBox(height: 16),
                Text('窗口按钮样式', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: enabled
                          ? () => _pickColor(
                              context,
                              '按钮图标颜色',
                              Color(
                                settings.titleBarButtonIconColorValue ??
                                    theme.colorScheme.onSurface.toARGB32(),
                              ),
                              (current, color) => current.copyWith(
                                titleBarButtonIconColorValue: color.toARGB32(),
                              ),
                            )
                          : null,
                      icon: _ColorSwatch(
                        color: Color(
                          settings.titleBarButtonIconColorValue ??
                              theme.colorScheme.onSurface.toARGB32(),
                        ),
                      ),
                      label: const Text('图标颜色'),
                    ),
                    OutlinedButton.icon(
                      onPressed: enabled
                          ? () => _pickColor(
                              context,
                              '按钮悬停底色',
                              Color(
                                settings.titleBarButtonHoverColorValue ??
                                    theme.colorScheme.onSurface
                                        .withValues(alpha: 0.14)
                                        .toARGB32(),
                              ),
                              (current, color) => current.copyWith(
                                titleBarButtonHoverColorValue: color.toARGB32(),
                              ),
                            )
                          : null,
                      icon: _ColorSwatch(
                        color: Color(
                          settings.titleBarButtonHoverColorValue ??
                              theme.colorScheme.onSurface
                                  .withValues(alpha: 0.14)
                                  .toARGB32(),
                        ),
                      ),
                      label: const Text('悬停底色'),
                    ),
                    OutlinedButton.icon(
                      onPressed: enabled
                          ? () => _pickColor(
                              context,
                              '关闭按钮悬停底色',
                              Color(settings.titleBarCloseHoverColorValue),
                              (current, color) => current.copyWith(
                                titleBarCloseHoverColorValue: color.toARGB32(),
                              ),
                            )
                          : null,
                      icon: _ColorSwatch(
                        color: Color(settings.titleBarCloseHoverColorValue),
                      ),
                      label: const Text('关闭悬停'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('窗口圆角', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Text(
                  '左上：${settings.titleBarRadiusTopLeft.round()} px',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarRadiusTopLeft,
                  min: 0,
                  max: 24,
                  divisions: 24,
                  onChanged: enabled
                      ? (v) => ref.read(themeSettingsProvider.notifier).update(
                          (c) => c.copyWith(titleBarRadiusTopLeft: v),
                        )
                      : null,
                ),
                Text(
                  '右上：${settings.titleBarRadiusTopRight.round()} px',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarRadiusTopRight,
                  min: 0,
                  max: 24,
                  divisions: 24,
                  onChanged: enabled
                      ? (v) => ref.read(themeSettingsProvider.notifier).update(
                          (c) => c.copyWith(titleBarRadiusTopRight: v),
                        )
                      : null,
                ),
                Text(
                  '左下：${settings.titleBarRadiusBottomLeft.round()} px',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarRadiusBottomLeft,
                  min: 0,
                  max: 24,
                  divisions: 24,
                  onChanged: enabled
                      ? (v) => ref.read(themeSettingsProvider.notifier).update(
                          (c) => c.copyWith(titleBarRadiusBottomLeft: v),
                        )
                      : null,
                ),
                Text(
                  '右下：${settings.titleBarRadiusBottomRight.round()} px',
                  style: theme.textTheme.labelMedium,
                ),
                Slider(
                  value: settings.titleBarRadiusBottomRight,
                  min: 0,
                  max: 24,
                  divisions: 24,
                  onChanged: enabled
                      ? (v) => ref.read(themeSettingsProvider.notifier).update(
                          (c) => c.copyWith(titleBarRadiusBottomRight: v),
                        )
                      : null,
                ),
                const SizedBox(height: 12),
                Text('窗口动画目标', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: false,
                      label: Text('窗口所在屏幕'),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      label: Text('跟随鼠标位置'),
                    ),
                  ],
                  selected: {settings.windowAnimFollowCursor},
                  onSelectionChanged: enabled
                      ? (selection) => ref
                          .read(themeSettingsProvider.notifier)
                          .update(
                            (c) => c.copyWith(
                              windowAnimFollowCursor: selection.first,
                            ),
                          )
                      : null,
                ),
              ],
            ],
            if (show(ThemeSettingsSection.background) &&
                settings.backgroundImageHistory.isNotEmpty) ...[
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

  String _fontLabel(String? fontFamily) {
    if (fontFamily == null || fontFamily.isEmpty) return '系统默认';
    if (fontFamily == UserFontService.family) return '自定义字体文件';
    return fontFamily;
  }

  Future<void> _pickTitleBarImage() async {
    final suppress = ref.read(suppressBackgroundTeardownProvider.notifier);
    suppress.state++;
    String? path;
    try {
      path = await ref
          .read(themeAssetServiceProvider)
          .pickAndCopyBackgroundImage();
    } finally {
      suppress.state = (suppress.state - 1).clamp(0, 1 << 20);
    }
    if (path == null || !mounted) return;
    final initial = ref
        .read(themeSettingsProvider)
        .copyWith(
          titleBarStyleMode: TitleBarStyleMode.image,
          titleBarImagePath: path,
        );
    final saved = await Navigator.of(context).push<AppThemeSettings>(
      MaterialPageRoute(
        builder: (_) => TitleBarImageEditorPage(initialSettings: initial),
      ),
    );
    if (saved == null || !mounted) return;
    await _run(
      () => ref.read(themeSettingsProvider.notifier).update((_) => saved),
    );
  }

  Future<void> _editTitleBarImage() async {
    final current = ref.read(themeSettingsProvider);
    final saved = await Navigator.of(context).push<AppThemeSettings>(
      MaterialPageRoute(
        builder: (_) => TitleBarImageEditorPage(initialSettings: current),
      ),
    );
    if (saved == null || !mounted) return;
    await _run(
      () => ref.read(themeSettingsProvider.notifier).update((_) => saved),
    );
  }

  Future<void> _pickFont(AppThemeSettings settings) async {
    final suppress = ref.read(suppressBackgroundTeardownProvider.notifier);
    suppress.state++;
    try {
      final result = await showFontPicker(
        context,
        currentFamily: settings.fontFamily,
      );
      if (result == null || !mounted) return;
      await _run(
        () => ref
            .read(themeSettingsProvider.notifier)
            .update(
              (current) => current.copyWith(fontFamily: result.family),
            ),
      );
    } finally {
      suppress.state = (suppress.state - 1).clamp(0, 1 << 20);
    }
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
      final suppress = ref.read(suppressBackgroundTeardownProvider.notifier);
      suppress.state++;
      String? copiedPath;
      try {
        copiedPath = await service.pickAndCopyBackgroundImage();
      } finally {
        suppress.state = (suppress.state - 1).clamp(0, 1 << 20);
      }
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
