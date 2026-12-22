import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../core/services/admin_service.dart';

/// Deterministic image adjustments run on-device; no image service is called.
class ProductImageProcessor {
  const ProductImageProcessor._();

  static Future<Uint8List> render({
    required Uint8List bytes,
    required String mimeType,
    double brightness = 0,
    double contrast = 1,
    double sharpness = 0,
    int maxDimension = 2048,
  }) {
    if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(mimeType)) {
      throw ArgumentError.value(mimeType, 'mimeType', 'Unsupported image type');
    }
    if (maxDimension < 32 || maxDimension > 4096) {
      throw ArgumentError.value(maxDimension, 'maxDimension');
    }
    return compute<Map<String, Object>, Uint8List>(_renderInIsolate, {
      'bytes': Uint8List.fromList(bytes),
      'mimeType': mimeType,
      'brightness': brightness.clamp(-0.5, 0.5).toDouble(),
      'contrast': contrast.clamp(0.5, 1.5).toDouble(),
      'sharpness': sharpness.clamp(0.0, 1.0).toDouble(),
      'maxDimension': maxDimension,
    }, debugLabel: 'product-image-edit');
  }
}

Uint8List _renderInIsolate(Map<String, Object> request) {
  final sourceBytes = request['bytes']! as Uint8List;
  final mimeType = request['mimeType']! as String;
  final decoded = img.decodeImage(sourceBytes);
  if (decoded == null) throw const FormatException('Unsupported image data');

  var image = img.bakeOrientation(decoded);
  final dimensionLimit = request['maxDimension']! as int;
  final sourceMaxDimension = image.width > image.height
      ? image.width
      : image.height;
  if (sourceMaxDimension > dimensionLimit) {
    image = _resizeToLongestSide(image, dimensionLimit);
  }

  image = img.adjustColor(
    image,
    brightness: 1 + (request['brightness']! as double),
    contrast: request['contrast']! as double,
  );
  final sharpness = request['sharpness']! as double;
  if (sharpness > 0) {
    image = img.convolution(
      image,
      filter: const [0, -1, 0, -1, 5, -1, 0, -1, 0],
      amount: sharpness,
    );
  }

  var quality = 88;
  while (true) {
    final encoded = _encode(image, mimeType, quality);
    if (encoded.length <= maxAdminImageBytes) return encoded;
    if (mimeType != 'image/png' && quality > 68) {
      quality = (quality - 8).clamp(68, 100).toInt();
      continue;
    }
    final longestSide = image.width > image.height ? image.width : image.height;
    if (longestSide <= 512) {
      throw const FormatException('Edited image cannot fit the 5 MB limit');
    }
    image = _resizeToLongestSide(image, (longestSide * 0.82).round());
    quality = 88;
  }
}

img.Image _resizeToLongestSide(img.Image image, int maxDimension) {
  final longestSide = image.width > image.height ? image.width : image.height;
  final scale = maxDimension / longestSide;
  return img.copyResize(
    image,
    width: (image.width * scale).round().clamp(1, image.width).toInt(),
    height: (image.height * scale).round().clamp(1, image.height).toInt(),
  );
}

Uint8List _encode(img.Image image, String mimeType, int quality) {
  final List<int> encoded = switch (mimeType) {
    'image/jpeg' => img.encodeJpg(image, quality: quality),
    'image/png' => img.encodePng(image),
    'image/webp' => img.encodeWebP(image, lossless: false, quality: quality),
    _ => throw ArgumentError.value(mimeType, 'mimeType'),
  };
  return Uint8List.fromList(encoded);
}
