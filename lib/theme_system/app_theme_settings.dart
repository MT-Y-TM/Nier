import 'liquid_glass_settings.dart';

/// 主题背景模式：纯色、渐变或图片。
enum ThemeBackgroundMode {
  solid('solid'),
  gradient('gradient'),
  image('image');

  const ThemeBackgroundMode(this.value);

  final String value;

  static ThemeBackgroundMode fromValue(String? value) {
    return ThemeBackgroundMode.values.firstWhere(
      (item) => item.value == value,
      orElse: () => ThemeBackgroundMode.solid,
    );
  }
}

/// 背景图片填充模式。
///
/// - [contain]：按原图比例完整展示（默认，避免裁剪）。
/// - [cover]：铺满容器并按最小覆盖尺寸自适应解码（对齐 Flutter PR #194665
///   `ResizeImagePolicy.cover` 语义）。
enum BackgroundImageFitMode {
  contain('contain'),
  cover('cover');

  const BackgroundImageFitMode(this.value);

  final String value;

  static BackgroundImageFitMode fromValue(String? value) {
    return BackgroundImageFitMode.values.firstWhere(
      (item) => item.value == value,
      orElse: () => BackgroundImageFitMode.contain,
    );
  }
}

/// Windows 窗口标题栏样式：
/// - [native]：Windows 原生标题栏（自动跟随亮/暗模式）
/// - [transparent]：隐藏自定义底色（透明，直接透出底层主题背景）
/// - [solid]：独立纯色
/// - [gradient]：独立渐变
/// - [image]：独立图片
enum TitleBarStyleMode {
  native('native'),
  transparent('transparent'),
  solid('solid'),
  gradient('gradient'),
  image('image');

  const TitleBarStyleMode(this.value);

  final String value;

  bool get isCustom => this != TitleBarStyleMode.native;

  static TitleBarStyleMode fromValue(String? value) {
    if (value == 'custom') return TitleBarStyleMode.transparent;
    return TitleBarStyleMode.values.firstWhere(
      (item) => item.value == value,
      orElse: () => TitleBarStyleMode.native,
    );
  }
}

/// 主题设置快照。所有字段都可 JSON 序列化，便于持久化到 SharedPreferences。
class AppThemeSettings {
  const AppThemeSettings({
    this.seedColorValue = 0xFF0E7490,
    this.fontFamily,
    this.cornerRadius = 8,
    this.liquidGlassInputsEnabled = false,
    this.liquidGlassSettings = const LiquidGlassSettings(),
    this.backgroundMode = ThemeBackgroundMode.solid,
    this.titleBarStyleMode = TitleBarStyleMode.native,
    this.titleBarSolidColorValue = 0xFF1E293B,
    this.titleBarGradientStartColorValue = 0xFF0E7490,
    this.titleBarGradientEndColorValue = 0xFF334155,
    this.titleBarGradientAngle = 0,
    this.titleBarGradientStop = 0.5,
    this.titleBarGradientSoftness = 0.5,
    this.titleBarImagePath,
    this.titleBarImageFitMode = BackgroundImageFitMode.cover,
    this.titleBarImageScale = 1,
    this.titleBarImageOffsetX = 0,
    this.titleBarImageOffsetY = 0,
    this.titleBarImageRotationDegrees = 0,
    this.titleBarImageBlurSigma = 0,
    this.titleBarImageOverlayOpacity = 0.15,
    this.titleBarButtonIconColorValue,
    this.titleBarButtonHoverColorValue,
    this.titleBarCloseHoverColorValue = 0xFFE81123,
    this.titleBarRadiusTopLeft = 0,
    this.titleBarRadiusTopRight = 0,
    this.titleBarRadiusBottomLeft = 0,
    this.titleBarRadiusBottomRight = 0,
    this.windowAnimFollowCursor = false,
    this.solidBackgroundColorValue = 0xFFF4F7F8,
    this.gradientStartColorValue = 0xFFF4F7F8,
    this.gradientEndColorValue = 0xFFE0F2FE,
    this.backgroundImagePath,
    this.imageFitMode = BackgroundImageFitMode.contain,
    this.imageScale = 1,
    this.imageOffsetX = 0,
    this.imageOffsetY = 0,
    this.imageRotationQuarterTurns = 0,
    double? imageRotationDegrees,
    this.imageOverlayOpacity = 0.35,
    this.imageBlurSigma = 0,
    this.recentBackgroundImages = const [],
    this.hiddenRecentBackgroundPaths = const [],
  }) : imageRotationDegrees =
           imageRotationDegrees ?? imageRotationQuarterTurns * 90.0;

  final int seedColorValue;
  final String? fontFamily;
  final double cornerRadius;
  final bool liquidGlassInputsEnabled;
  final LiquidGlassSettings liquidGlassSettings;
  final ThemeBackgroundMode backgroundMode;
  final TitleBarStyleMode titleBarStyleMode;
  final int titleBarSolidColorValue;
  final int titleBarGradientStartColorValue;
  final int titleBarGradientEndColorValue;
  final double titleBarGradientAngle;
  final double titleBarGradientStop;
  final double titleBarGradientSoftness;
  final String? titleBarImagePath;
  final BackgroundImageFitMode titleBarImageFitMode;
  final double titleBarImageScale;
  final double titleBarImageOffsetX;
  final double titleBarImageOffsetY;
  final double titleBarImageRotationDegrees;
  final double titleBarImageBlurSigma;
  final double titleBarImageOverlayOpacity;
  final int? titleBarButtonIconColorValue;
  final int? titleBarButtonHoverColorValue;
  final int titleBarCloseHoverColorValue;
  final double titleBarRadiusTopLeft;
  final double titleBarRadiusTopRight;
  final double titleBarRadiusBottomLeft;
  final double titleBarRadiusBottomRight;
  /// Windows 自定义标题栏动画目标：false = 窗口所在屏幕，true = 跟随鼠标位置。
  final bool windowAnimFollowCursor;
  final int solidBackgroundColorValue;
  final int gradientStartColorValue;
  final int gradientEndColorValue;
  final String? backgroundImagePath;
  final BackgroundImageFitMode imageFitMode;
  final double imageScale;
  final double imageOffsetX;
  final double imageOffsetY;
  final int imageRotationQuarterTurns;
  final double imageRotationDegrees;
  final double imageOverlayOpacity;
  final double imageBlurSigma;
  final List<BackgroundImagePreset> recentBackgroundImages;
  final List<String> hiddenRecentBackgroundPaths;

  /// 最近背景图最多保留的数量。
  static const recentBackgroundLimit = 5;

  /// 对外展示的背景历史：当前图片排在最前，隐藏项会被过滤。
  List<BackgroundImagePreset> get backgroundImageHistory => _uniqueBackgrounds([
    if (backgroundImagePath?.isNotEmpty == true &&
        !hiddenRecentBackgroundPaths.contains(backgroundImagePath))
      BackgroundImagePreset.fromTheme(this),
    ...recentBackgroundImages.where(
      (item) => !hiddenRecentBackgroundPaths.contains(item.path),
    ),
  ]);

  /// 切换设置时把旧背景记入历史，供“最近使用的背景”恢复。
  AppThemeSettings rememberBackgroundsFrom(AppThemeSettings previous) =>
      copyWith(
        recentBackgroundImages: _uniqueBackgrounds([
          if (backgroundImagePath?.isNotEmpty == true &&
              !previous.hiddenRecentBackgroundPaths.contains(
                backgroundImagePath,
              ))
            BackgroundImagePreset.fromTheme(this),
          ...previous.backgroundImageHistory,
          ...recentBackgroundImages,
        ]),
        hiddenRecentBackgroundPaths:
            backgroundImagePath == previous.backgroundImagePath
            ? previous.hiddenRecentBackgroundPaths
            : previous.hiddenRecentBackgroundPaths
                  .where((path) => path != backgroundImagePath)
                  .toList(),
      );

  static List<BackgroundImagePreset> _uniqueBackgrounds(
    Iterable<BackgroundImagePreset> entries,
  ) {
    final paths = <String>{};
    return List.unmodifiable(
      entries
          .where((entry) => entry.path.isNotEmpty && paths.add(entry.path))
          .take(recentBackgroundLimit),
    );
  }

  factory AppThemeSettings.defaults() {
    return const AppThemeSettings();
  }

  AppThemeSettings copyWith({
    int? seedColorValue,
    Object? fontFamily = _unset,
    double? cornerRadius,
    bool? liquidGlassInputsEnabled,
    LiquidGlassSettings? liquidGlassSettings,
    ThemeBackgroundMode? backgroundMode,
    TitleBarStyleMode? titleBarStyleMode,
    int? titleBarSolidColorValue,
    int? titleBarGradientStartColorValue,
    int? titleBarGradientEndColorValue,
    double? titleBarGradientAngle,
    double? titleBarGradientStop,
    double? titleBarGradientSoftness,
    Object? titleBarImagePath = _unset,
    BackgroundImageFitMode? titleBarImageFitMode,
    double? titleBarImageScale,
    double? titleBarImageOffsetX,
    double? titleBarImageOffsetY,
    double? titleBarImageRotationDegrees,
    double? titleBarImageBlurSigma,
    double? titleBarImageOverlayOpacity,
    Object? titleBarButtonIconColorValue = _unset,
    Object? titleBarButtonHoverColorValue = _unset,
    int? titleBarCloseHoverColorValue,
    double? titleBarRadiusTopLeft,
    double? titleBarRadiusTopRight,
    double? titleBarRadiusBottomLeft,
    double? titleBarRadiusBottomRight,
    bool? windowAnimFollowCursor,
    int? solidBackgroundColorValue,
    int? gradientStartColorValue,
    int? gradientEndColorValue,
    Object? backgroundImagePath = _unset,
    BackgroundImageFitMode? imageFitMode,
    double? imageScale,
    double? imageOffsetX,
    double? imageOffsetY,
    int? imageRotationQuarterTurns,
    double? imageRotationDegrees,
    double? imageOverlayOpacity,
    double? imageBlurSigma,
    List<BackgroundImagePreset>? recentBackgroundImages,
    List<String>? hiddenRecentBackgroundPaths,
  }) {
    final nextQuarterTurns =
        (imageRotationQuarterTurns ?? this.imageRotationQuarterTurns) % 4;
    return AppThemeSettings(
      recentBackgroundImages:
          recentBackgroundImages ?? this.recentBackgroundImages,
      hiddenRecentBackgroundPaths:
          hiddenRecentBackgroundPaths ?? this.hiddenRecentBackgroundPaths,
      seedColorValue: seedColorValue ?? this.seedColorValue,
      fontFamily: identical(fontFamily, _unset)
          ? this.fontFamily
          : fontFamily as String?,
      cornerRadius: (cornerRadius ?? this.cornerRadius).clamp(0, 32).toDouble(),
      liquidGlassInputsEnabled:
          liquidGlassInputsEnabled ?? this.liquidGlassInputsEnabled,
      liquidGlassSettings: liquidGlassSettings ?? this.liquidGlassSettings,
      backgroundMode: backgroundMode ?? this.backgroundMode,
      titleBarStyleMode: titleBarStyleMode ?? this.titleBarStyleMode,
      titleBarSolidColorValue:
          titleBarSolidColorValue ?? this.titleBarSolidColorValue,
      titleBarGradientStartColorValue:
          titleBarGradientStartColorValue ??
          this.titleBarGradientStartColorValue,
      titleBarGradientEndColorValue:
          titleBarGradientEndColorValue ?? this.titleBarGradientEndColorValue,
      titleBarGradientAngle: _normalizeDegrees(
        titleBarGradientAngle ?? this.titleBarGradientAngle,
      ),
      titleBarGradientStop:
          (titleBarGradientStop ?? this.titleBarGradientStop)
              .clamp(0.0, 1.0)
              .toDouble(),
      titleBarGradientSoftness:
          (titleBarGradientSoftness ?? this.titleBarGradientSoftness)
              .clamp(0.02, 0.5)
              .toDouble(),
      titleBarImagePath: identical(titleBarImagePath, _unset)
          ? this.titleBarImagePath
          : titleBarImagePath as String?,
      titleBarImageFitMode:
          titleBarImageFitMode ?? this.titleBarImageFitMode,
      titleBarImageScale: (titleBarImageScale ?? this.titleBarImageScale)
          .clamp(0.5, 12)
          .toDouble(),
      titleBarImageOffsetX:
          (titleBarImageOffsetX ?? this.titleBarImageOffsetX)
              .clamp(-1, 1)
              .toDouble(),
      titleBarImageOffsetY:
          (titleBarImageOffsetY ?? this.titleBarImageOffsetY)
              .clamp(-1, 1)
              .toDouble(),
      titleBarImageRotationDegrees: _normalizeDegrees(
        titleBarImageRotationDegrees ?? this.titleBarImageRotationDegrees,
      ),
      titleBarImageBlurSigma:
          (titleBarImageBlurSigma ?? this.titleBarImageBlurSigma)
              .clamp(0, 20)
              .toDouble(),
      titleBarImageOverlayOpacity:
          (titleBarImageOverlayOpacity ?? this.titleBarImageOverlayOpacity)
              .clamp(0, 0.85)
              .toDouble(),
      titleBarButtonIconColorValue:
          identical(titleBarButtonIconColorValue, _unset)
              ? this.titleBarButtonIconColorValue
              : titleBarButtonIconColorValue as int?,
      titleBarButtonHoverColorValue:
          identical(titleBarButtonHoverColorValue, _unset)
              ? this.titleBarButtonHoverColorValue
              : titleBarButtonHoverColorValue as int?,
      titleBarCloseHoverColorValue:
          titleBarCloseHoverColorValue ?? this.titleBarCloseHoverColorValue,
      titleBarRadiusTopLeft:
          (titleBarRadiusTopLeft ?? this.titleBarRadiusTopLeft)
              .clamp(0, 24)
              .toDouble(),
      titleBarRadiusTopRight:
          (titleBarRadiusTopRight ?? this.titleBarRadiusTopRight)
              .clamp(0, 24)
              .toDouble(),
      titleBarRadiusBottomLeft:
          (titleBarRadiusBottomLeft ?? this.titleBarRadiusBottomLeft)
              .clamp(0, 24)
              .toDouble(),
      titleBarRadiusBottomRight:
          (titleBarRadiusBottomRight ?? this.titleBarRadiusBottomRight)
              .clamp(0, 24)
              .toDouble(),
      windowAnimFollowCursor:
          windowAnimFollowCursor ?? this.windowAnimFollowCursor,
      solidBackgroundColorValue:
          solidBackgroundColorValue ?? this.solidBackgroundColorValue,
      gradientStartColorValue:
          gradientStartColorValue ?? this.gradientStartColorValue,
      gradientEndColorValue:
          gradientEndColorValue ?? this.gradientEndColorValue,
      backgroundImagePath: identical(backgroundImagePath, _unset)
          ? this.backgroundImagePath
          : backgroundImagePath as String?,
      imageFitMode: imageFitMode ?? this.imageFitMode,
      imageScale: (imageScale ?? this.imageScale).clamp(0.5, 12).toDouble(),
      imageOffsetX: (imageOffsetX ?? this.imageOffsetX).clamp(-1, 1).toDouble(),
      imageOffsetY: (imageOffsetY ?? this.imageOffsetY).clamp(-1, 1).toDouble(),
      imageRotationQuarterTurns: nextQuarterTurns,
      imageRotationDegrees: imageRotationDegrees == null
          ? (imageRotationQuarterTurns == null
                ? this.imageRotationDegrees
                : nextQuarterTurns * 90.0)
          : _normalizeDegrees(imageRotationDegrees),
      imageOverlayOpacity: (imageOverlayOpacity ?? this.imageOverlayOpacity)
          .clamp(0, 0.85)
          .toDouble(),
      imageBlurSigma: (imageBlurSigma ?? this.imageBlurSigma)
          .clamp(0, 20)
          .toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
    'seedColorValue': seedColorValue,
    'fontFamily': fontFamily,
    'cornerRadius': cornerRadius,
    'liquidGlassInputsEnabled': liquidGlassInputsEnabled,
    'liquidGlassSettings': liquidGlassSettings.toJson(),
    'backgroundMode': backgroundMode.value,
    'titleBarStyleMode': titleBarStyleMode.value,
    'titleBarSolidColorValue': titleBarSolidColorValue,
    'titleBarGradientStartColorValue': titleBarGradientStartColorValue,
    'titleBarGradientEndColorValue': titleBarGradientEndColorValue,
    'titleBarGradientAngle': titleBarGradientAngle,
    'titleBarGradientStop': titleBarGradientStop,
    'titleBarGradientSoftness': titleBarGradientSoftness,
    'titleBarImagePath': titleBarImagePath,
    'titleBarImageFitMode': titleBarImageFitMode.value,
    'titleBarImageScale': titleBarImageScale,
    'titleBarImageOffsetX': titleBarImageOffsetX,
    'titleBarImageOffsetY': titleBarImageOffsetY,
    'titleBarImageRotationDegrees': titleBarImageRotationDegrees,
    'titleBarImageBlurSigma': titleBarImageBlurSigma,
    'titleBarImageOverlayOpacity': titleBarImageOverlayOpacity,
    'titleBarButtonIconColorValue': titleBarButtonIconColorValue,
    'titleBarButtonHoverColorValue': titleBarButtonHoverColorValue,
    'titleBarCloseHoverColorValue': titleBarCloseHoverColorValue,
    'titleBarRadiusTopLeft': titleBarRadiusTopLeft,
    'titleBarRadiusTopRight': titleBarRadiusTopRight,
    'titleBarRadiusBottomLeft': titleBarRadiusBottomLeft,
    'titleBarRadiusBottomRight': titleBarRadiusBottomRight,
    'windowAnimFollowCursor': windowAnimFollowCursor,
    'solidBackgroundColorValue': solidBackgroundColorValue,
    'gradientStartColorValue': gradientStartColorValue,
    'gradientEndColorValue': gradientEndColorValue,
    'backgroundImagePath': backgroundImagePath,
    'imageFitMode': imageFitMode.value,
    'imageScale': imageScale,
    'imageOffsetX': imageOffsetX,
    'imageOffsetY': imageOffsetY,
    'imageRotationQuarterTurns': imageRotationQuarterTurns,
    'imageRotationDegrees': imageRotationDegrees,
    'imageOverlayOpacity': imageOverlayOpacity,
    'imageBlurSigma': imageBlurSigma,
    'recentBackgroundImages': backgroundImageHistory
        .map((item) => item.toJson())
        .toList(),
    'hiddenRecentBackgroundPaths': hiddenRecentBackgroundPaths,
  };

  factory AppThemeSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return AppThemeSettings.defaults();
    }
    final defaults = AppThemeSettings.defaults();
    final imageRotationQuarterTurns =
        ((json['imageRotationQuarterTurns'] as num?)?.toInt() ??
            defaults.imageRotationQuarterTurns) %
        4;
    final hasHistory = json.containsKey('recentBackgroundImages');
    final history = hasHistory
        ? (json['recentBackgroundImages'] as List? ?? const [])
              .whereType<Map>()
              .map(
                (item) => BackgroundImagePreset.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
        : <BackgroundImagePreset>[];
    return AppThemeSettings(
      recentBackgroundImages: _uniqueBackgrounds([
        ...history,
        if (!hasHistory &&
            (json['backgroundImagePath'] as String?)?.isNotEmpty == true)
          BackgroundImagePreset.fromJson(json),
      ]),
      hiddenRecentBackgroundPaths:
          (json['hiddenRecentBackgroundPaths'] as List? ?? const [])
              .whereType<String>()
              .toList(),
      seedColorValue:
          (json['seedColorValue'] as num?)?.toInt() ?? defaults.seedColorValue,
      fontFamily: (json['fontFamily'] as String?)?.trim().isNotEmpty == true
          ? (json['fontFamily'] as String).trim()
          : null,
      liquidGlassInputsEnabled:
          json['liquidGlassInputsEnabled'] as bool? ?? false,
      liquidGlassSettings: LiquidGlassSettings.fromJson(
        json['liquidGlassSettings'] as Map<String, dynamic>?,
      ),
      cornerRadius:
          ((json['cornerRadius'] as num?)?.toDouble() ?? defaults.cornerRadius)
              .clamp(0, 32)
              .toDouble(),
      backgroundMode: ThemeBackgroundMode.fromValue(
        json['backgroundMode'] as String?,
      ),
      titleBarStyleMode: TitleBarStyleMode.fromValue(
        json['titleBarStyleMode'] as String?,
      ),
      titleBarSolidColorValue:
          (json['titleBarSolidColorValue'] as num?)?.toInt() ??
          defaults.titleBarSolidColorValue,
      titleBarGradientStartColorValue:
          (json['titleBarGradientStartColorValue'] as num?)?.toInt() ??
          defaults.titleBarGradientStartColorValue,
      titleBarGradientEndColorValue:
          (json['titleBarGradientEndColorValue'] as num?)?.toInt() ??
          defaults.titleBarGradientEndColorValue,
      titleBarGradientAngle: _normalizeDegrees(
        (json['titleBarGradientAngle'] as num?)?.toDouble() ??
            defaults.titleBarGradientAngle,
      ),
      titleBarGradientStop:
          ((json['titleBarGradientStop'] as num?)?.toDouble() ??
                  defaults.titleBarGradientStop)
              .clamp(0.0, 1.0)
              .toDouble(),
      titleBarGradientSoftness:
          ((json['titleBarGradientSoftness'] as num?)?.toDouble() ??
                  defaults.titleBarGradientSoftness)
              .clamp(0.02, 0.5)
              .toDouble(),
      titleBarImagePath: json['titleBarImagePath'] as String?,
      titleBarImageFitMode: BackgroundImageFitMode.fromValue(
        json['titleBarImageFitMode'] as String?,
      ),
      titleBarImageScale:
          ((json['titleBarImageScale'] as num?)?.toDouble() ??
                  defaults.titleBarImageScale)
              .clamp(0.5, 12)
              .toDouble(),
      titleBarImageOffsetX:
          ((json['titleBarImageOffsetX'] as num?)?.toDouble() ??
                  defaults.titleBarImageOffsetX)
              .clamp(-1, 1)
              .toDouble(),
      titleBarImageOffsetY:
          ((json['titleBarImageOffsetY'] as num?)?.toDouble() ??
                  defaults.titleBarImageOffsetY)
              .clamp(-1, 1)
              .toDouble(),
      titleBarImageRotationDegrees: _normalizeDegrees(
        (json['titleBarImageRotationDegrees'] as num?)?.toDouble() ??
            defaults.titleBarImageRotationDegrees,
      ),
      titleBarImageBlurSigma:
          ((json['titleBarImageBlurSigma'] as num?)?.toDouble() ??
                  defaults.titleBarImageBlurSigma)
              .clamp(0, 20)
              .toDouble(),
      titleBarImageOverlayOpacity:
          ((json['titleBarImageOverlayOpacity'] as num?)?.toDouble() ??
                  defaults.titleBarImageOverlayOpacity)
              .clamp(0, 0.85)
              .toDouble(),
      titleBarButtonIconColorValue:
          (json['titleBarButtonIconColorValue'] as num?)?.toInt(),
      titleBarButtonHoverColorValue:
          (json['titleBarButtonHoverColorValue'] as num?)?.toInt(),
      titleBarCloseHoverColorValue:
          (json['titleBarCloseHoverColorValue'] as num?)?.toInt() ??
          defaults.titleBarCloseHoverColorValue,
      titleBarRadiusTopLeft:
          ((json['titleBarRadiusTopLeft'] as num?)?.toDouble() ??
                  defaults.titleBarRadiusTopLeft)
              .clamp(0, 24)
              .toDouble(),
      titleBarRadiusTopRight:
          ((json['titleBarRadiusTopRight'] as num?)?.toDouble() ??
                  defaults.titleBarRadiusTopRight)
              .clamp(0, 24)
              .toDouble(),
      titleBarRadiusBottomLeft:
          ((json['titleBarRadiusBottomLeft'] as num?)?.toDouble() ??
                  defaults.titleBarRadiusBottomLeft)
              .clamp(0, 24)
              .toDouble(),
      titleBarRadiusBottomRight:
          ((json['titleBarRadiusBottomRight'] as num?)?.toDouble() ??
                  defaults.titleBarRadiusBottomRight)
              .clamp(0, 24)
              .toDouble(),
      windowAnimFollowCursor:
          json['windowAnimFollowCursor'] as bool? ??
          defaults.windowAnimFollowCursor,
      solidBackgroundColorValue:
          (json['solidBackgroundColorValue'] as num?)?.toInt() ??
          defaults.solidBackgroundColorValue,
      gradientStartColorValue:
          (json['gradientStartColorValue'] as num?)?.toInt() ??
          defaults.gradientStartColorValue,
      gradientEndColorValue:
          (json['gradientEndColorValue'] as num?)?.toInt() ??
          defaults.gradientEndColorValue,
      backgroundImagePath: json['backgroundImagePath'] as String?,
      imageFitMode: BackgroundImageFitMode.fromValue(
        json['imageFitMode'] as String?,
      ),
      imageScale:
          ((json['imageScale'] as num?)?.toDouble() ?? defaults.imageScale)
              .clamp(0.5, 3)
              .toDouble(),
      imageOffsetX:
          ((json['imageOffsetX'] as num?)?.toDouble() ?? defaults.imageOffsetX)
              .clamp(-1, 1)
              .toDouble(),
      imageOffsetY:
          ((json['imageOffsetY'] as num?)?.toDouble() ?? defaults.imageOffsetY)
              .clamp(-1, 1)
              .toDouble(),
      imageRotationQuarterTurns: imageRotationQuarterTurns,
      imageRotationDegrees: _normalizeDegrees(
        (json['imageRotationDegrees'] as num?)?.toDouble() ??
            imageRotationQuarterTurns * 90.0,
      ),
      imageOverlayOpacity:
          ((json['imageOverlayOpacity'] as num?)?.toDouble() ??
                  defaults.imageOverlayOpacity)
              .clamp(0, 0.85)
              .toDouble(),
      imageBlurSigma:
          ((json['imageBlurSigma'] as num?)?.toDouble() ??
                  defaults.imageBlurSigma)
              .clamp(0, 20)
              .toDouble(),
    );
  }
}

/// 只保存图片相关参数，恢复旧壁纸时不会覆盖之后的配色或圆角调整。
class BackgroundImagePreset {
  const BackgroundImagePreset({required this.path, required this.settings});

  final String path;
  final AppThemeSettings settings;

  factory BackgroundImagePreset.fromTheme(AppThemeSettings theme) =>
      BackgroundImagePreset(
        path: theme.backgroundImagePath!,
        settings: theme.copyWith(recentBackgroundImages: const []),
      );

  AppThemeSettings applyTo(AppThemeSettings current) => current.copyWith(
    backgroundMode: ThemeBackgroundMode.image,
    backgroundImagePath: path,
    imageFitMode: settings.imageFitMode,
    imageScale: settings.imageScale,
    imageOffsetX: settings.imageOffsetX,
    imageOffsetY: settings.imageOffsetY,
    imageRotationQuarterTurns: settings.imageRotationQuarterTurns,
    imageRotationDegrees: settings.imageRotationDegrees,
    imageOverlayOpacity: settings.imageOverlayOpacity,
    imageBlurSigma: settings.imageBlurSigma,
    hiddenRecentBackgroundPaths: current.hiddenRecentBackgroundPaths
        .where((item) => item != path)
        .toList(),
  );

  Map<String, dynamic> toJson() => {
    'backgroundImagePath': path,
    'imageFitMode': settings.imageFitMode.value,
    'imageScale': settings.imageScale,
    'imageOffsetX': settings.imageOffsetX,
    'imageOffsetY': settings.imageOffsetY,
    'imageRotationQuarterTurns': settings.imageRotationQuarterTurns,
    'imageRotationDegrees': settings.imageRotationDegrees,
    'imageOverlayOpacity': settings.imageOverlayOpacity,
    'imageBlurSigma': settings.imageBlurSigma,
  };

  factory BackgroundImagePreset.fromJson(Map<String, dynamic> json) {
    final theme = AppThemeSettings.fromJson({
      ...json,
      'recentBackgroundImages': <dynamic>[],
    });
    return BackgroundImagePreset(
      path: theme.backgroundImagePath ?? '',
      settings: theme,
    );
  }
}

const Object _unset = Object();

double _normalizeDegrees(double value) {
  final normalized = value % 360;
  return normalized < 0 ? normalized + 360 : normalized;
}
