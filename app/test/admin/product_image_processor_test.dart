import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lvc_tarmani/core/services/admin_service.dart';
import 'package:lvc_tarmani/features/admin/product_image_processor.dart';

Uint8List _gradientPng() {
  final image = img.Image(width: 96, height: 72, numChannels: 4);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      image.setPixelRgba(
        x,
        y,
        (x * 2).clamp(0, 255),
        (y * 3).clamp(0, 255),
        ((x + y) * 2).clamp(0, 255),
        255,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test(
    'brightness, contrast, and sharpening produce a bounded local preview',
    () async {
      final original = _gradientPng();
      final unchanged = await ProductImageProcessor.render(
        bytes: original,
        mimeType: 'image/png',
        maxDimension: 64,
      );
      final edited = await ProductImageProcessor.render(
        bytes: original,
        mimeType: 'image/png',
        brightness: 0.2,
        contrast: 1.2,
        sharpness: 0.6,
        maxDimension: 64,
      );

      final decoded = img.decodeImage(edited);
      expect(decoded, isNotNull);
      expect(decoded!.width, lessThanOrEqualTo(64));
      expect(decoded.height, lessThanOrEqualTo(64));
      expect(edited.length, lessThanOrEqualTo(maxAdminImageBytes));
      expect(edited, isNot(equals(unchanged)));
      expect(
        AdminPickedImage.fromBytes(
          edited,
          name: 'edited.png',
          declaredMimeType: 'image/png',
        ).mimeType,
        'image/png',
      );
    },
  );

  test('preserves JPEG, PNG, and WebP output formats', () async {
    final decoded = img.decodeImage(_gradientPng())!;
    final fixtures = <String, Uint8List>{
      'image/jpeg': Uint8List.fromList(img.encodeJpg(decoded, quality: 85)),
      'image/png': Uint8List.fromList(img.encodePng(decoded)),
      'image/webp': img.encodeWebP(decoded, lossless: false, quality: 80),
    };
    final names = <String, String>{
      'image/jpeg': 'edited.jpg',
      'image/png': 'edited.png',
      'image/webp': 'edited.webp',
    };

    for (final entry in fixtures.entries) {
      final output = await ProductImageProcessor.render(
        bytes: entry.value,
        mimeType: entry.key,
        brightness: -0.05,
        contrast: 1.05,
        sharpness: 0.2,
      );
      final checked = AdminPickedImage.fromBytes(
        output,
        name: names[entry.key]!,
        declaredMimeType: entry.key,
      );
      expect(checked.mimeType, entry.key);
      expect(output.length, lessThanOrEqualTo(maxAdminImageBytes));
      expect(img.decodeImage(output), isNotNull);
    }
  });
}
