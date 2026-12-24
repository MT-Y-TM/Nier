import 'package:material_ui/material_ui.dart';

import 'background_readability.dart';

/// 根据壁纸可读性生成一套「前景/背景始终有足够对比度」的 ThemeData。
///
/// 弹窗、下拉菜单、Slider、Chip、导航栏等组件经常直接使用主题里的
/// canvasColor / popupMenuTheme / sliderTheme；如果只改 textTheme，
/// 就可能出现背景和文字同时接近黑色、完全看不清的问题。
/// 这里统一为所有浮层和控件指定同一组前景色与深色/浅色 scrim。
ThemeData readableSurfaceTheme(ThemeData base, BackgroundReadability readability) {
  final foreground = readability.foreground;
  final lightText = foreground.computeLuminance() > 0.45;
  final scrim = lightText
      ? Colors.black.withValues(alpha: 0.72)
      : Colors.white.withValues(alpha: 0.92);
  final softScrim = lightText
      ? Colors.black.withValues(alpha: 0.55)
      : Colors.white.withValues(alpha: 0.82);

  TextStyle readable(TextStyle? style) =>
      (style ?? const TextStyle()).copyWith(color: foreground, shadows: const []);
  final border = BorderSide(color: foreground.withValues(alpha: 0.8));
  final originalInput = base.inputDecorationTheme;

  return base.copyWith(
    canvasColor: scrim,
    textTheme: base.textTheme.copyWith(
      displayLarge: readable(base.textTheme.displayLarge),
      displayMedium: readable(base.textTheme.displayMedium),
      displaySmall: readable(base.textTheme.displaySmall),
      headlineLarge: readable(base.textTheme.headlineLarge),
      headlineMedium: readable(base.textTheme.headlineMedium),
      headlineSmall: readable(base.textTheme.headlineSmall),
      titleLarge: readable(base.textTheme.titleLarge),
      titleMedium: readable(base.textTheme.titleMedium),
      titleSmall: readable(base.textTheme.titleSmall),
      bodyLarge: readable(base.textTheme.bodyLarge),
      bodyMedium: readable(base.textTheme.bodyMedium),
      bodySmall: readable(base.textTheme.bodySmall),
      labelLarge: readable(base.textTheme.labelLarge),
      labelMedium: readable(base.textTheme.labelMedium),
      labelSmall: readable(base.textTheme.labelSmall),
    ),
    colorScheme: base.colorScheme.copyWith(
      onSurface: foreground,
      onSurfaceVariant: foreground,
    ),
    iconTheme: base.iconTheme.copyWith(color: foreground),
    textSelectionTheme: base.textSelectionTheme.copyWith(
      cursorColor: foreground,
      selectionHandleColor: foreground,
      selectionColor: foreground.withValues(alpha: 0.25),
    ),
    listTileTheme: base.listTileTheme.copyWith(
      textColor: foreground,
      iconColor: foreground,
      titleTextStyle: readable(base.textTheme.bodyLarge),
      subtitleTextStyle: readable(base.textTheme.bodyMedium),
      leadingAndTrailingTextStyle: readable(base.textTheme.bodyMedium),
    ),
    inputDecorationTheme: originalInput.copyWith(
      fillColor: scrim.withValues(alpha: 0.35),
      labelStyle: readable(originalInput.labelStyle),
      floatingLabelStyle: readable(originalInput.floatingLabelStyle),
      hintStyle: readable(originalInput.hintStyle),
      helperStyle: readable(originalInput.helperStyle),
      prefixIconColor: foreground,
      suffixIconColor: foreground,
      enabledBorder: (originalInput.enabledBorder ??
              originalInput.border ??
              const OutlineInputBorder())
          .copyWith(borderSide: border),
      focusedBorder: (originalInput.focusedBorder ??
              originalInput.border ??
              const OutlineInputBorder())
          .copyWith(borderSide: border.copyWith(width: 2)),
      disabledBorder: (originalInput.disabledBorder ??
              originalInput.border ??
              const OutlineInputBorder())
          .copyWith(borderSide: border.copyWith(color: foreground.withValues(alpha: 0.3))),
    ),
    cardTheme: base.cardTheme.copyWith(color: scrim),
    dialogTheme: base.dialogTheme.copyWith(backgroundColor: scrim),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: scrim,
      modalBackgroundColor: scrim,
    ),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Colors.transparent,
      foregroundColor: foreground,
      iconTheme: IconThemeData(color: foreground),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      backgroundColor: softScrim,
      iconTheme: WidgetStatePropertyAll(IconThemeData(color: foreground)),
      labelTextStyle: WidgetStatePropertyAll(readable(base.textTheme.labelMedium)),
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: scrim,
      textStyle: readable(base.popupMenuTheme.textStyle ?? base.textTheme.bodyLarge),
    ),
    dropdownMenuTheme: base.dropdownMenuTheme.copyWith(
      textStyle: readable(base.dropdownMenuTheme.textStyle ?? base.textTheme.bodyLarge),
      menuStyle: MenuStyle(backgroundColor: WidgetStatePropertyAll(scrim)),
    ),
    menuTheme: MenuThemeData(
      style: (base.menuTheme.style ?? const MenuStyle()).copyWith(
        backgroundColor: WidgetStatePropertyAll(scrim),
      ),
    ),
    tooltipTheme: base.tooltipTheme.copyWith(
      textStyle: readable(base.tooltipTheme.textStyle ?? base.textTheme.bodySmall),
      decoration: BoxDecoration(color: scrim, borderRadius: BorderRadius.circular(8)),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: softScrim,
      selectedColor: foreground.withValues(alpha: 0.22),
      labelStyle: readable(base.chipTheme.labelStyle),
      secondaryLabelStyle: readable(base.chipTheme.secondaryLabelStyle),
      side: border,
    ),
    dividerTheme: base.dividerTheme.copyWith(
      color: foreground.withValues(alpha: 0.22),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: foreground,
      inactiveTrackColor: foreground.withValues(alpha: 0.28),
      thumbColor: foreground,
      overlayColor: foreground.withValues(alpha: 0.16),
      valueIndicatorColor: scrim,
      valueIndicatorTextStyle: readable(base.sliderTheme.valueIndicatorTextStyle),
    ),
    switchTheme: base.switchTheme.copyWith(
      thumbColor: WidgetStatePropertyAll(foreground),
      trackColor: WidgetStatePropertyAll(foreground.withValues(alpha: 0.45)),
    ),
    checkboxTheme: base.checkboxTheme.copyWith(side: border),
    radioTheme: base.radioTheme.copyWith(
      fillColor: WidgetStatePropertyAll(foreground),
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: foreground,
      circularTrackColor: foreground.withValues(alpha: 0.2),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      backgroundColor: scrim,
      contentTextStyle: readable(base.snackBarTheme.contentTextStyle),
    ),
    textButtonTheme: TextButtonThemeData(
      style: (base.textButtonTheme.style ?? const ButtonStyle()).copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => foreground.withValues(
            alpha: states.contains(WidgetState.disabled) ? 0.5 : 1,
          ),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => foreground.withValues(
            alpha: states.contains(WidgetState.disabled) ? 0.5 : 1,
          ),
        ),
        side: WidgetStatePropertyAll(border),
      ),
    ),
  );
}
