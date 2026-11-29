/// Nier 主题/外观自定义系统（迁移自 next_ddl）。
///
/// 对外主要 API：
/// - [themeSettingsProvider] / [themeModeProvider]：主题设置与亮暗模式
/// - [buildNierTheme]：根据亮暗模式和设置构建 ThemeData
/// - [NierThemeBackground] / [NierThemeAppShell]：背景层与应用外壳
/// - [ThemeSettingsCard]：可直接嵌入设置页的主题设置卡片
library;

export 'app_theme.dart';
export 'app_theme_settings.dart';
export 'background.dart';
export 'background_readability.dart';
export 'contrast_theme.dart';
export 'glass_input.dart';
export 'liquid_glass_settings.dart';
export 'settings/background_image_editor_page.dart';
export 'settings/liquid_glass_controls.dart';
export 'settings/theme_settings_card.dart';
export 'theme_asset_service.dart';
export 'theme_controller.dart';
