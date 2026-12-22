import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lvc_tarmani/core/services/admin_service.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:lvc_tarmani/features/admin/product_image_editor_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('crop result is previewed and only returned after acceptance', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final settings = AppSettings(await SharedPreferences.getInstance());
    final pixels = img.Image(width: 320, height: 240, numChannels: 4);
    for (var y = 0; y < pixels.height; y++) {
      for (var x = 0; x < pixels.width; x++) {
        pixels.setPixelRgba(x, y, x % 256, y % 256, (x + y) % 256, 255);
      }
    }
    final source = AdminPickedImage.fromBytes(
      Uint8List.fromList(img.encodePng(pixels)),
      name: 'source.png',
      declaredMimeType: 'image/png',
    );
    AdminPickedImage? result;

    await tester.pumpWidget(
      ChangeNotifierProvider<AppSettings>.value(
        value: settings,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<AdminPickedImage>(
                    MaterialPageRoute(
                      builder: (_) => ProductImageEditorPage(source: source),
                    ),
                  );
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open editor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    for (
      var attempt = 0;
      attempt < 60 && find.text('Crop and continue').evaluate().isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Crop and continue'), findsOneWidget);
    await tester.tap(find.text('Crop and continue'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    for (
      var attempt = 0;
      attempt < 30 && find.text('Accept edit').evaluate().isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Accept edit'), findsOneWidget);
    expect(find.text('Brightness'), findsOneWidget);
    await tester.tap(find.text('Accept edit'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    for (var attempt = 0; attempt < 30 && result == null; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(result, isNotNull);
    expect(result!.mimeType, 'image/png');
    expect(img.decodeImage(result!.bytes), isNotNull);
    expect(result!.bytes, isNot(equals(source.bytes)));
  });
}
