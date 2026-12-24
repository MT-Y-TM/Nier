import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nier/theme_system/theme_system.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppThemeSettings _sampleSettings() {
  return const AppThemeSettings(
    seedColorValue: 0xFF123456,
    fontFamily: 'Noto Sans SC',
    cornerRadius: 14,
    liquidGlassInputsEnabled: true,
    liquidGlassSettings: LiquidGlassSettings(
      blur: 12,
      refractionHeight: 22,
      refractionAmount: 9,
      dispersion: 0.3,
      tintOpacity: 0.6,
      highlight: 0.8,
    ),
    backgroundMode: ThemeBackgroundMode.image,
    solidBackgroundColorValue: 0xFF101010,
    gradientStartColorValue: 0xFF112233,
    gradientEndColorValue: 0xFF445566,
    backgroundImagePath: '/tmp/background-a.jpg',
    imageScale: 1.6,
    imageOffsetX: 0.2,
    imageOffsetY: -0.4,
    imageRotationQuarterTurns: 1,
    imageRotationDegrees: 135,
    imageOverlayOpacity: 0.5,
    imageBlurSigma: 4,
    recentBackgroundImages: [
      BackgroundImagePreset(
        path: '/tmp/background-a.jpg',
        settings: AppThemeSettings(
          backgroundImagePath: '/tmp/background-a.jpg',
          imageScale: 1.6,
        ),
      ),
      BackgroundImagePreset(
        path: '/tmp/background-b.jpg',
        settings: AppThemeSettings(
          backgroundImagePath: '/tmp/background-b.jpg',
          imageScale: 0.8,
        ),
      ),
    ],
    hiddenRecentBackgroundPaths: ['/tmp/hidden.jpg'],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppThemeSettings JSON', () {
    test('完整字段往返序列化保持一致', () {
      final original = _sampleSettings();
      final restored = AppThemeSettings.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );

      expect(restored.seedColorValue, original.seedColorValue);
      expect(restored.fontFamily, original.fontFamily);
      expect(restored.cornerRadius, original.cornerRadius);
      expect(
        restored.liquidGlassInputsEnabled,
        original.liquidGlassInputsEnabled,
      );
      expect(restored.liquidGlassSettings.toJson(), {
        'blur': 12.0,
        'refractionHeight': 22.0,
        'refractionAmount': 9.0,
        'dispersion': 0.3,
        'tintOpacity': 0.6,
        'highlight': 0.8,
      });
      expect(restored.backgroundMode, ThemeBackgroundMode.image);
      expect(
        restored.solidBackgroundColorValue,
        original.solidBackgroundColorValue,
      );
      expect(
        restored.gradientStartColorValue,
        original.gradientStartColorValue,
      );
      expect(restored.gradientEndColorValue, original.gradientEndColorValue);
      expect(restored.backgroundImagePath, original.backgroundImagePath);
      expect(restored.imageScale, original.imageScale);
      expect(restored.imageOffsetX, original.imageOffsetX);
      expect(restored.imageOffsetY, original.imageOffsetY);
      expect(restored.imageRotationQuarterTurns, 1);
      expect(restored.imageRotationDegrees, 135);
      expect(restored.imageOverlayOpacity, original.imageOverlayOpacity);
      expect(restored.imageBlurSigma, original.imageBlurSigma);
      expect(restored.hiddenRecentBackgroundPaths, ['/tmp/hidden.jpg']);
      expect(
        restored.backgroundImageHistory.map((item) => item.path).toList(),
        ['/tmp/background-a.jpg', '/tmp/background-b.jpg'],
      );
    });

    test('空 JSON 与损坏字段回退默认值', () {
      final defaults = AppThemeSettings.fromJson(null);
      expect(
        defaults.seedColorValue,
        AppThemeSettings.defaults().seedColorValue,
      );
      expect(defaults.backgroundMode, ThemeBackgroundMode.solid);

      final restored = AppThemeSettings.fromJson({
        'cornerRadius': 99,
        'imageScale': 0.1,
        'imageRotationDegrees': -90,
        'backgroundMode': 'unknown',
      });
      expect(restored.cornerRadius, 32);
      expect(restored.imageScale, 0.5);
      expect(restored.imageRotationDegrees, 270);
      expect(restored.backgroundMode, ThemeBackgroundMode.solid);
    });
  });

  group('AppThemeSettings copyWith', () {
    test('圆角、缩放、偏移、遮罩和模糊都在边界内', () {
      const settings = AppThemeSettings();
      expect(settings.copyWith(cornerRadius: 100).cornerRadius, 32);
      expect(settings.copyWith(cornerRadius: -5).cornerRadius, 0);
      expect(settings.copyWith(imageScale: 99).imageScale, 12);
      expect(settings.copyWith(imageScale: 0.01).imageScale, 0.5);
      expect(settings.copyWith(imageOffsetX: 4).imageOffsetX, 1);
      expect(settings.copyWith(imageOffsetY: -4).imageOffsetY, -1);
      expect(
        settings.copyWith(imageOverlayOpacity: 2).imageOverlayOpacity,
        0.85,
      );
      expect(settings.copyWith(imageOverlayOpacity: -1).imageOverlayOpacity, 0);
      expect(settings.copyWith(imageBlurSigma: 99).imageBlurSigma, 20);
      expect(settings.copyWith(imageBlurSigma: -1).imageBlurSigma, 0);
    });

    test('旋转角度归一化且四分之一圈取模', () {
      const settings = AppThemeSettings();
      expect(
        settings.copyWith(imageRotationDegrees: -90).imageRotationDegrees,
        270,
      );
      expect(
        settings.copyWith(imageRotationDegrees: 450).imageRotationDegrees,
        90,
      );
      final quarterTurn = settings.copyWith(imageRotationQuarterTurns: 5);
      expect(quarterTurn.imageRotationQuarterTurns, 1);
      expect(quarterTurn.imageRotationDegrees, 90);
    });

    test('fontFamily 与 backgroundImagePath 支持显式清空', () {
      const settings = AppThemeSettings(
        fontFamily: 'Roboto',
        backgroundImagePath: '/tmp/a.jpg',
      );
      expect(settings.copyWith(fontFamily: null).fontFamily, isNull);
      expect(
        settings.copyWith(backgroundImagePath: null).backgroundImagePath,
        isNull,
      );
      expect(settings.copyWith().fontFamily, 'Roboto');
    });
  });

  group('背景历史与预设', () {
    test('rememberBackgroundsFrom 保留旧背景并去重限量', () {
      final first = const AppThemeSettings(
        backgroundMode: ThemeBackgroundMode.image,
        backgroundImagePath: '/tmp/a.jpg',
      );
      final second = first.copyWith(backgroundImagePath: '/tmp/b.jpg');
      final remembered = second.rememberBackgroundsFrom(first);

      expect(
        remembered.backgroundImageHistory.map((item) => item.path).toList(),
        ['/tmp/b.jpg', '/tmp/a.jpg'],
      );

      final third = remembered.copyWith(backgroundImagePath: '/tmp/c.jpg');
      final chain = third.rememberBackgroundsFrom(remembered);
      expect(chain.backgroundImageHistory.first.path, '/tmp/c.jpg');
      expect(
        chain.backgroundImageHistory.length,
        lessThanOrEqualTo(AppThemeSettings.recentBackgroundLimit),
      );
    });

    test('恢复预设只改图片参数，不覆盖配色与圆角', () {
      final preset = BackgroundImagePreset(
        path: '/tmp/wall.jpg',
        settings: const AppThemeSettings(
          backgroundImagePath: '/tmp/wall.jpg',
          imageScale: 2,
          imageOffsetX: 0.5,
          imageOffsetY: -0.5,
          imageRotationDegrees: 45,
          imageOverlayOpacity: 0.6,
          imageBlurSigma: 8,
        ),
      );
      final current = const AppThemeSettings(
        seedColorValue: 0xFF00FF00,
        cornerRadius: 20,
        backgroundMode: ThemeBackgroundMode.gradient,
      );
      final restored = preset.applyTo(current);

      expect(restored.backgroundMode, ThemeBackgroundMode.image);
      expect(restored.backgroundImagePath, '/tmp/wall.jpg');
      expect(restored.imageScale, 2);
      expect(restored.imageOffsetX, 0.5);
      expect(restored.imageOffsetY, -0.5);
      expect(restored.imageRotationDegrees, 45);
      expect(restored.imageOverlayOpacity, 0.6);
      expect(restored.imageBlurSigma, 8);
      expect(restored.seedColorValue, 0xFF00FF00);
      expect(restored.cornerRadius, 20);
    });

    test('隐藏路径不会出现在历史中', () {
      const settings = AppThemeSettings(
        backgroundImagePath: '/tmp/hidden.jpg',
        hiddenRecentBackgroundPaths: ['/tmp/hidden.jpg'],
      );
      expect(settings.backgroundImageHistory, isEmpty);
    });
  });

  group('ThemeMode 持久化', () {
    test('纯逻辑解析未知值回退跟随系统，并识别跟随壁纸标记', () {
      expect(themeModeFromStorage('light'), ThemeMode.light);
      expect(themeModeFromStorage('dark'), ThemeMode.dark);
      expect(themeModeFromStorage('system'), ThemeMode.system);
      expect(themeModeFromStorage('wallpaper'), ThemeMode.system);
      expect(themeModeFromStorage(null), ThemeMode.system);
      expect(themeModeFromStorage('oops'), ThemeMode.system);
      expect(followWallpaperFromStorage('wallpaper'), isTrue);
      expect(followWallpaperFromStorage('dark'), isFalse);
      expect(followWallpaperFromStorage(null), isFalse);
    });

    test('跟随壁纸模式与亮暗模式可互相切换并持久化', () async {
      SharedPreferences.setMockInitialValues({
        themeModeStorageKey: 'wallpaper',
      });
      final controller = ThemeSettingsController(autoLoad: false);
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.followWallpaper, isTrue);
      expect(controller.themeMode, ThemeMode.system);

      await controller.setBrightnessMode(ThemeMode.light);
      expect(controller.followWallpaper, isFalse);
      expect(controller.themeMode, ThemeMode.light);

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString(themeModeStorageKey), 'light');

      await controller.setFollowWallpaper();
      expect(controller.followWallpaper, isTrue);
      expect(
        preferences.getString(themeModeStorageKey),
        themeModeWallpaperValue,
      );
    });

    test('自适应遮罩：深色壁纸在浅色模式需白遮罩，浅色壁纸在深色模式需黑遮罩', () {
      final darkWallpaper = BackgroundReadability.forColor(
        const Color(0xFF101418),
      );
      expect(darkWallpaper.lightVeilOpacity, greaterThan(0.5));
      expect(darkWallpaper.darkVeilOpacity, 0);

      final lightWallpaper = BackgroundReadability.forColor(
        const Color(0xFFF5F7FA),
      );
      expect(lightWallpaper.lightVeilOpacity, 0);
      expect(lightWallpaper.darkVeilOpacity, greaterThan(0.5));
    });

    testWidgets('WallpaperRegion 默认保留亮暗模式，仅在跟随壁纸时覆盖对比度主题', (tester) async {
      final darkWallpaper = BackgroundReadability.forColor(
        const Color(0xFF0A0A0A),
      );
      late ThemeData capturedTheme;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNierTheme(Brightness.light, AppThemeSettings.defaults()),
          home: WallpaperReadability(
            value: darkWallpaper,
            followWallpaper: false,
            child: WallpaperRegion(
              child: Builder(
                builder: (context) {
                  capturedTheme = Theme.of(context);
                  return const Text('probe');
                },
              ),
            ),
          ),
        ),
      );
      // 非跟随壁纸模式下，即便壁纸是纯黑，浅色模式的卡片与文字依然保持浅色主题。
      expect(capturedTheme.brightness, Brightness.light);
      expect(
        capturedTheme.colorScheme.onSurface.computeLuminance(),
        lessThan(0.2),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildNierTheme(Brightness.light, AppThemeSettings.defaults()),
          home: WallpaperReadability(
            value: darkWallpaper,
            followWallpaper: true,
            child: WallpaperRegion(
              child: Builder(
                builder: (context) {
                  capturedTheme = Theme.of(context);
                  return const Text('probe');
                },
              ),
            ),
          ),
        ),
      );
      // 开启跟随壁纸后，纯黑壁纸会将文字切换为白色，卡片切换为深色 scrim。
      expect(
        capturedTheme.textTheme.bodyMedium?.color,
        const Color(0xFFFFFFFF),
      );
    });

    test('控制器从 SharedPreferences 加载并写回主题模式与设置', () async {
      SharedPreferences.setMockInitialValues({
        themeSettingsStorageKey: jsonEncode(
          const AppThemeSettings(
            seedColorValue: 0xFFABCDEF,
            cornerRadius: 18,
          ).toJson(),
        ),
        themeModeStorageKey: 'light',
      });

      final controller = ThemeSettingsController(autoLoad: false);
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.themeMode, ThemeMode.light);
      expect(controller.state.seedColorValue, 0xFFABCDEF);
      expect(controller.state.cornerRadius, 18);

      var notifications = 0;
      controller.addListener((_) => notifications++);
      await controller.setBrightnessMode(ThemeMode.dark);
      expect(controller.themeMode, ThemeMode.dark);
      expect(notifications, greaterThan(0));

      await controller.update((current) => current.copyWith(cornerRadius: 24));

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString(themeModeStorageKey), 'dark');
      final stored =
          jsonDecode(preferences.getString(themeSettingsStorageKey)!)
              as Map<String, dynamic>;
      expect(stored['cornerRadius'], 24.0);
      expect(stored['seedColorValue'], 0xFFABCDEF);
    });

    test('加载前的手动修改不会被旧存储覆盖', () async {
      SharedPreferences.setMockInitialValues({
        themeSettingsStorageKey: jsonEncode(
          const AppThemeSettings(seedColorValue: 0xFF111111).toJson(),
        ),
        themeModeStorageKey: 'dark',
      });

      final controller = ThemeSettingsController(autoLoad: false);
      addTearDown(controller.dispose);

      // 模拟启动阶段加载尚未完成时，用户已经修改了主题。
      final loading = controller.load();
      await controller.update(
        (current) => current.copyWith(seedColorValue: 0xFF222222),
      );
      await loading;
      expect(controller.state.seedColorValue, 0xFF222222);
      expect(controller.themeMode, ThemeMode.dark);
    });
  });

  group('主题构建与组件渲染', () {
    test('buildNierTheme 注入玻璃扩展并应用设置', () {
      final theme = buildNierTheme(
        Brightness.dark,
        const AppThemeSettings(
          cornerRadius: 18,
          liquidGlassInputsEnabled: true,
          fontFamily: 'Roboto',
        ),
      );
      final glass = theme.extension<InputGlassTheme>();
      expect(glass, isNotNull);
      expect(glass!.enabled, isTrue);
      expect(glass.radius, 18);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Roboto');
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, Colors.transparent);
    });

    testWidgets('ThemeSettingsCard 可在 ProviderScope 中渲染', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildNierTheme(
              Brightness.light,
              AppThemeSettings.defaults(),
            ),
            home: const Scaffold(
              body: SingleChildScrollView(child: ThemeSettingsCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('主题设置'), findsOneWidget);
      expect(find.text('亮暗模式'), findsOneWidget);
      expect(find.text('液态玻璃输入框'), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-radius')), findsOneWidget);
    });
  });
}
