import 'package:flutter_test/flutter_test.dart';
import 'package:nier/theme_system/adaptive_cover_image.dart';
import 'package:nier/theme_system/app_theme_settings.dart';

void main() {
  group('computeCoverTargetSize', () {
    test('matches Flutter ResizeImagePolicy.cover example (4000x2667 -> 353x182)', () {
      final size = computeCoverTargetSize(
        sourceWidth: 4000,
        sourceHeight: 2667,
        targetWidth: 353,
        targetHeight: 182,
      );
      expect(size.width, 353);
      expect(size.height, 236);
    });

    test('covers tall container with wide image', () {
      final size = computeCoverTargetSize(
        sourceWidth: 1600,
        sourceHeight: 900,
        targetWidth: 200,
        targetHeight: 450,
      );
      expect(size.width, 800);
      expect(size.height, 450);
    });

    test('does not upscale when allowUpscaling is false', () {
      final size = computeCoverTargetSize(
        sourceWidth: 400,
        sourceHeight: 300,
        targetWidth: 1200,
        targetHeight: 900,
      );
      expect(size.width, 400);
      expect(size.height, 300);
    });

    test('upscales when allowUpscaling is true', () {
      final size = computeCoverTargetSize(
        sourceWidth: 400,
        sourceHeight: 300,
        targetWidth: 1200,
        targetHeight: 600,
        allowUpscaling: true,
      );
      expect(size.width, 1200);
      expect(size.height, 900);
    });
  });

  group('quantizeCoverDimension', () {
    test('rounds positive values up to step multiples', () {
      expect(quantizeCoverDimension(1), 32);
      expect(quantizeCoverDimension(32), 32);
      expect(quantizeCoverDimension(32.1), 64);
      expect(quantizeCoverDimension(0), 0);
      expect(quantizeCoverDimension(-10), 0);
    });
  });

  group('AppThemeSettings.imageFitMode', () {
    test('defaults to contain and round-trips through JSON', () {
      final defaults = AppThemeSettings.defaults();
      expect(defaults.imageFitMode, BackgroundImageFitMode.contain);

      final cover = defaults.copyWith(
        imageFitMode: BackgroundImageFitMode.cover,
      );
      final restored = AppThemeSettings.fromJson(cover.toJson());
      expect(restored.imageFitMode, BackgroundImageFitMode.cover);

      final unknown = AppThemeSettings.fromJson({'imageFitMode': 'invalid'});
      expect(unknown.imageFitMode, BackgroundImageFitMode.contain);
    });
  });
}
