import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/services/admin_service.dart';

void main() {
  Uint8List jpeg([int length = 12]) {
    final bytes = Uint8List(length);
    bytes.setRange(0, 3, [0xff, 0xd8, 0xff]);
    return bytes;
  }

  Matcher problem(AdminImageProblem value) => isA<AdminImageException>().having(
    (exception) => exception.problem,
    'problem',
    value,
  );

  group('Byte-based upload validation', () {
    test(
      'accepts JPEG bytes and generates JPEG metadata independent of file name',
      () {
        final image = AdminPickedImage.fromBytes(jpeg(), name: 'unsafe.exe');
        expect(image.mimeType, 'image/jpeg');
        expect(image.extension, 'jpg');
      },
    );

    test('accepts PNG signature', () {
      final image = AdminPickedImage.fromBytes(
        Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
        name: 'photo.png',
        declaredMimeType: 'image/png',
      );
      expect(image.mimeType, 'image/png');
      expect(image.extension, 'png');
    });

    test('accepts WebP signature', () {
      final image = AdminPickedImage.fromBytes(
        Uint8List.fromList([
          0x52,
          0x49,
          0x46,
          0x46,
          0,
          0,
          0,
          0,
          0x57,
          0x45,
          0x42,
          0x50,
        ]),
        name: 'photo.webp',
        declaredMimeType: 'image/webp',
      );
      expect(image.mimeType, 'image/webp');
      expect(image.extension, 'webp');
    });

    test('allows exactly the byte limit', () {
      final image = AdminPickedImage.fromBytes(
        jpeg(maxAdminImageBytes),
        name: 'limit.jpg',
      );
      expect(image.bytes.length, maxAdminImageBytes);
    });

    test('rejects images above the byte limit', () {
      expect(
        () => AdminPickedImage.fromBytes(
          jpeg(maxAdminImageBytes + 1),
          name: 'large.jpg',
        ),
        throwsA(problem(AdminImageProblem.tooLarge)),
      );
    });

    test('rejects empty bytes and a spoofed extension', () {
      for (final bytes in [
        Uint8List(0),
        Uint8List.fromList('not an image'.codeUnits),
      ]) {
        expect(
          () => AdminPickedImage.fromBytes(bytes, name: 'photo.jpg'),
          throwsA(problem(AdminImageProblem.unsupported)),
        );
      }
    });

    test('rejects a mismatching or disallowed declared MIME', () {
      for (final mime in [
        'image/png',
        'image/svg+xml',
        'application/octet-stream',
      ]) {
        expect(
          () => AdminPickedImage.fromBytes(
            jpeg(),
            name: 'photo.jpg',
            declaredMimeType: mime,
          ),
          throwsA(problem(AdminImageProblem.unsupported)),
        );
      }
    });

    test('normalizes declared MIME parameters and casing', () {
      expect(
        AdminPickedImage.fromBytes(
          jpeg(),
          name: 'photo.jpg',
          declaredMimeType: 'IMAGE/JPEG; charset=binary',
        ).mimeType,
        'image/jpeg',
      );
    });

    test('copies selected bytes to isolate the source buffer', () {
      final bytes = jpeg();
      final image = AdminPickedImage.fromBytes(bytes, name: 'photo.jpg');
      bytes[0] = 0;
      expect(image.bytes[0], 0xff);
    });
  });

  group('Admin raw catalog mappings', () {
    test('retains all existing image paths in their stored gallery order', () {
      final row = <String, dynamic>{
        'product_images': [
          {'storage_path': 'product/second.jpg', 'sort_order': 1},
          {'storage_path': 'product/first.jpg', 'sort_order': 0},
        ],
      };
      expect(AdminService.imagePaths(row), [
        'product/first.jpg',
        'product/second.jpg',
      ]);
    });

    test(
      'retains inactive variants for editing and cancellation integrity',
      () {
        final row = <String, dynamic>{
          'product_variants': [
            {'id': 'old', 'is_active': false, 'stock_quantity': 2},
            {'id': 'new', 'is_active': true, 'stock_quantity': 5},
          ],
        };
        expect(AdminService.variants(row).length, 2);
        expect(AdminService.variants(row).first['is_active'], isFalse);
      },
    );

    test('private cost accepts one-to-one and list-shaped admin relations', () {
      expect(
        AdminService.costPrice({
          'product_costs': {'cost_price': 12.5},
        }),
        12.5,
      );
      expect(
        AdminService.costPrice({
          'product_costs': [
            {'cost_price': '0.00'},
          ],
        }),
        0,
      );
      expect(AdminService.costPrice({'product_costs': []}), isNull);
      expect(AdminService.costPrice({}), isNull);
      expect(
        AdminService.costPrice({
          'product_costs': {'cost_price': null},
        }),
        isNull,
      );
    });

    test('missing gallery and variants produce empty lists', () {
      expect(AdminService.imagePaths({}), isEmpty);
      expect(AdminService.variants({}), isEmpty);
    });
  });
}
