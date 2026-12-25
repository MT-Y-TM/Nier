import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 计算满足 `ResizeImagePolicy.cover` 语义的最小覆盖解码尺寸。
///
/// 对齐 Flutter PR #194665：保持原图宽高比，选择刚好能够完全覆盖
/// `(targetWidth, targetHeight)` 的最小整数尺寸（向上取整）。
/// 当 [allowUpscaling] 为 false 且目标尺寸大于原图时，返回原图尺寸。
ui.TargetImageSize computeCoverTargetSize({
  required int sourceWidth,
  required int sourceHeight,
  required int targetWidth,
  required int targetHeight,
  bool allowUpscaling = false,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0) {
    return ui.TargetImageSize(width: targetWidth, height: targetHeight);
  }
  if (targetWidth <= 0 || targetHeight <= 0) {
    return ui.TargetImageSize(width: sourceWidth, height: sourceHeight);
  }

  final scaleX = targetWidth / sourceWidth;
  final scaleY = targetHeight / sourceHeight;
  final scale = math.max(scaleX, scaleY);

  if (!allowUpscaling && scale >= 1.0) {
    return ui.TargetImageSize(width: sourceWidth, height: sourceHeight);
  }

  final width = (sourceWidth * scale).ceil();
  final height = (sourceHeight * scale).ceil();
  return ui.TargetImageSize(width: width, height: height);
}

/// 将目标像素尺寸按 [step] 向上对齐，避免桌面端拖动窗口边缘时每 1px 都重新解码大图。
int quantizeCoverDimension(double pixels, {int step = 32}) {
  if (!pixels.isFinite || pixels <= 0) return 0;
  final rounded = pixels.ceil();
  if (step <= 1) return rounded;
  return ((rounded + step - 1) ~/ step) * step;
}

/// 在 Flutter 3.50.4 上提供与 `ResizeImagePolicy.cover` 等价的自适应解码 [ImageProvider]。
///
/// 待升级到包含原生 `ResizeImagePolicy.cover` 的 Flutter 稳定版后，
/// 可直接替换为 `ResizeImage(imageProvider, width: ..., height: ..., policy: ResizeImagePolicy.cover)`。
@immutable
class AdaptiveCoverImage extends ImageProvider<AdaptiveCoverImageKey> {
  const AdaptiveCoverImage(
    this.imageProvider, {
    required this.width,
    required this.height,
    this.allowUpscaling = false,
  }) : assert(width > 0 && height > 0);

  final ImageProvider imageProvider;

  /// 目标容器宽度（物理像素）。
  final int width;

  /// 目标容器高度（物理像素）。
  final int height;

  /// 是否允许放大超过原图尺寸。
  final bool allowUpscaling;

  @override
  Future<AdaptiveCoverImageKey> obtainKey(ImageConfiguration configuration) {
    Completer<AdaptiveCoverImageKey>? completer;
    SynchronousFuture<AdaptiveCoverImageKey>? result;
    imageProvider.obtainKey(configuration).then((Object key) {
      if (completer == null) {
        result = SynchronousFuture<AdaptiveCoverImageKey>(
          AdaptiveCoverImageKey(key, width, height, allowUpscaling),
        );
      } else {
        completer.complete(
          AdaptiveCoverImageKey(key, width, height, allowUpscaling),
        );
      }
    });
    if (result != null) {
      return result!;
    }
    completer = Completer<AdaptiveCoverImageKey>();
    return completer.future;
  }

  @override
  ImageStreamCompleter loadImage(
    AdaptiveCoverImageKey key,
    ImageDecoderCallback decode,
  ) {
    Future<ui.Codec> decodeCover(
      ui.ImmutableBuffer buffer, {
      ui.TargetImageSizeCallback? getTargetSize,
    }) {
      assert(
        getTargetSize == null,
        'AdaptiveCoverImage cannot be composed with another ImageProvider that '
        'applies getTargetSize.',
      );
      return decode(
        buffer,
        getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
          return computeCoverTargetSize(
            sourceWidth: intrinsicWidth,
            sourceHeight: intrinsicHeight,
            targetWidth: key.width,
            targetHeight: key.height,
            allowUpscaling: key.allowUpscaling,
          );
        },
      );
    }

    final completer = imageProvider.loadImage(
      key.providerCacheKey,
      decodeCover,
    );
    if (!kReleaseMode) {
      completer.debugLabel =
          '${completer.debugLabel} - Cover(${key.width}×${key.height})';
    }
    return completer;
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) return false;
    return other is AdaptiveCoverImage &&
        other.imageProvider == imageProvider &&
        other.width == width &&
        other.height == height &&
        other.allowUpscaling == allowUpscaling;
  }

  @override
  int get hashCode =>
      Object.hash(imageProvider, width, height, allowUpscaling);
}

@immutable
class AdaptiveCoverImageKey {
  const AdaptiveCoverImageKey(
    this.providerCacheKey,
    this.width,
    this.height,
    this.allowUpscaling,
  );

  final Object providerCacheKey;
  final int width;
  final int height;
  final bool allowUpscaling;

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) return false;
    return other is AdaptiveCoverImageKey &&
        other.providerCacheKey == providerCacheKey &&
        other.width == width &&
        other.height == height &&
        other.allowUpscaling == allowUpscaling;
  }

  @override
  int get hashCode =>
      Object.hash(providerCacheKey, width, height, allowUpscaling);
}
