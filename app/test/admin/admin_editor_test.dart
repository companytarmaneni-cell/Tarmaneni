import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:lvc_tarmani/core/services/admin_service.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:lvc_tarmani/features/admin/product_editor_page.dart';
import 'package:lvc_tarmani/features/admin/product_image_editor_page.dart';
import 'package:lvc_tarmani/features/auth/login_page.dart';
import 'package:lvc_tarmani/features/auth/update_password_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _EditorService extends AdminService {
  _EditorService()
    : super(
        SupabaseClient(
          'https://unit.invalid',
          'unit-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );

  int saves = 0;
  bool categoryFailure = false;
  Completer<AdminSaveResult>? pendingSave;
  Map<String, dynamic>? savedPayload;
  List<Map<String, dynamic>>? savedVariants;
  List<String>? savedPaths;
  List<AdminProductImageInput>? savedImageOrder;

  @override
  Future<List<Map<String, dynamic>>> categories() async {
    if (categoryFailure) throw StateError('internal database details');
    return [
      {
        'id': 'category',
        'name_ar': 'رجال',
        'name_en': 'Men',
        'is_active': true,
      },
    ];
  }

  @override
  Future<AdminSaveResult> saveProduct({
    required String productId,
    required Map<String, dynamic> payload,
    required List<Map<String, dynamic>> variants,
    required List<String> existingImagePaths,
    List<AdminPickedImage> newImages = const [],
    List<AdminProductImageInput>? imageOrder,
  }) async {
    saves++;
    savedPayload = payload;
    savedVariants = variants;
    savedPaths = existingImagePaths;
    savedImageOrder = imageOrder;
    return pendingSave?.future ??
        Future.value(
          AdminSaveResult(
            id: productId,
            cleanup: const AdminCleanupResult(removed: 0, pending: false),
          ),
        );
  }
}

Map<String, dynamic> _product() => {
  'id': '11111111-1111-4111-8111-111111111111',
  'category_id': 'category',
  'name_ar': 'قميص',
  'name_en': 'Shirt',
  'description_ar': '',
  'description_en': '',
  'price': 10,
  'sale_price': null,
  'stock_quantity': 4,
  'sku': 'SHIRT',
  'is_active': true,
  'product_images': [],
  'product_variants': [],
};

Finder _field(String label) => find
    .ancestor(
      of: find.byWidgetPredicate(
        (widget) =>
            widget is InputDecorator && widget.decoration.labelText == label,
      ),
      matching: find.byType(TextFormField),
    )
    .first;

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final finder = _field(label);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, value);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<AppSettings> _pump(WidgetTester tester, Widget page) async {
  SharedPreferences.setMockInitialValues({'language': 'en'});
  final settings = AppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    ChangeNotifierProvider<AppSettings>.value(
      value: settings,
      child: MaterialApp(home: page),
    ),
  );
  // Let async category requests complete outside fake time. pumpAndSettle can
  // wait forever while an indeterminate LinearProgressIndicator is animating.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 10)),
  );
  await tester.pump();
  return settings;
}

void main() {
  testWidgets(
    'sign-in validates email and password without calling a backend',
    (tester) async {
      await _pump(tester, const LoginPage());
      await _tap(tester, 'Sign in');
      expect(find.text('Enter a valid email address'), findsOneWidget);
      expect(find.text('Enter your password'), findsOneWidget);
    },
  );

  testWidgets(
    'auth language action updates all visible labels through settings',
    (tester) async {
      final settings = await _pump(tester, const LoginPage());
      await _tap(tester, 'العربية');
      await tester.pumpAndSettle();
      expect(settings.isArabic, isTrue);
      expect(find.text('مرحباً بعودتك'), findsOneWidget);
      expect(find.text('البريد الإلكتروني'), findsOneWidget);
    },
  );

  testWidgets('signup requires a strong password and matching confirmation', (
    tester,
  ) async {
    await _pump(tester, const LoginPage());
    await _tap(tester, 'Create an account');
    await _enter(tester, 'Full name', 'Test User');
    await _enter(tester, 'Email address', 'test@example.com');
    await _enter(tester, 'Password', 'short');
    await _enter(tester, 'Confirm password', 'different');
    await _tap(tester, 'Create account');
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(find.text('Passwords do not match'), findsOneWidget);
  });

  testWidgets('recovery form validates before updating the session password', (
    tester,
  ) async {
    var finished = false;
    await _pump(tester, UpdatePasswordPage(onFinished: () => finished = true));
    await _tap(tester, 'Save password');
    expect(find.text('Use 8 to 128 characters'), findsOneWidget);
    expect(find.text('Passwords do not match'), findsNothing);
    await _enter(tester, 'New password', 'StrongPassword123');
    await _tap(tester, 'Save password');
    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(find.text('Use 8 to 128 characters'), findsNothing);
    expect(finished, isFalse);
  });

  testWidgets('quick add requires a name and selling price, not a category', (
    tester,
  ) async {
    final service = _EditorService();
    await _pump(tester, ProductEditorPage(service: service));
    expect(
      tester.state<FormState>(find.byType(Form).first).validate(),
      isFalse,
    );
    await tester.pump();
    expect(service.saves, 0);
    expect(
      find.text('Enter a product name in either language'),
      findsNWidgets(2),
    );
    expect(find.text('Select an active category'), findsNothing);
  });

  testWidgets(
    'sale price above base and fractional stock prevent transactional save',
    (tester) async {
      final service = _EditorService();
      await _pump(
        tester,
        ProductEditorPage(service: service, product: _product()),
      );
      await _enter(tester, 'Sale price (SYP, optional)', '11');
      await _enter(
        tester,
        'Product inventory (optional; defaults to zero)',
        '1.5',
      );
      expect(
        tester.state<FormState>(find.byType(Form).first).validate(),
        isFalse,
      );
      await tester.pump();
      expect(
        find.text('Sale price cannot exceed the base price'),
        findsOneWidget,
      );
      expect(
        find.text('Enter a whole number from 0 to 1000000000'),
        findsOneWidget,
      );
      expect(service.saves, 0);
    },
  );

  testWidgets('selling, sale, and cost prices save directly as SYP', (
    tester,
  ) async {
    final service = _EditorService();
    final product = _product()..['price'] = 120000;
    await _pump(tester, ProductEditorPage(service: service, product: product));
    await _enter(tester, 'Sale price (SYP, optional)', '90000');
    await _enter(tester, 'Cost price (SYP, optional — admin only)', '72000');
    await _tap(tester, 'Save product');

    expect(service.savedPayload!['price'], 120000);
    expect(service.savedPayload!['sale_price'], 90000);
    expect(service.savedPayload!['cost_price'], 72000);
    expect(service.savedPayload!.containsKey('currency'), isFalse);
    expect(find.byKey(const ValueKey('price-entry-currency')), findsNothing);
  });

  testWidgets(
    'editor has no currency selector and labels every amount as SYP',
    (tester) async {
      final service = _EditorService();
      await _pump(
        tester,
        ProductEditorPage(service: service, product: _product()),
      );
      expect(_field('Selling price (SYP)'), findsOneWidget);
      expect(find.text('Sale price (SYP, optional)'), findsOneWidget);
      expect(
        find.text('Cost price (SYP, optional — admin only)'),
        findsOneWidget,
      );
      expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
      expect(find.textContaining('USD'), findsNothing);
      expect(
        tester
            .widget<TextFormField>(_field('Selling price (SYP)'))
            .controller!
            .text,
        '10',
      );
    },
  );

  testWidgets(
    'non-finite cost cannot crash margin preview or pass validation',
    (tester) async {
      final service = _EditorService();
      await _pump(
        tester,
        ProductEditorPage(service: service, product: _product()),
      );
      await _enter(tester, 'Cost price (SYP, optional — admin only)', 'NaN');
      expect(tester.takeException(), isNull);
      expect(find.text('Unit margin — admin only'), findsNothing);
      expect(
        tester.state<FormState>(find.byType(Form).first).validate(),
        isFalse,
      );
      expect(service.saves, 0);
    },
  );

  testWidgets('quick add accepts one name, selling price and no other data', (
    tester,
  ) async {
    final service = _EditorService();
    await _pump(tester, ProductEditorPage(service: service));
    await _enter(tester, 'Arabic name (or English)', 'قميص جديد');
    await _enter(tester, 'Selling price (SYP)', '120000');
    await _enter(tester, 'Product inventory (optional; defaults to zero)', '');
    await _tap(tester, 'Save product');
    expect(service.saves, 1);
    expect(service.savedPayload!['name_ar'], 'قميص جديد');
    expect(service.savedPayload!['name_en'], 'قميص جديد');
    expect(service.savedPayload!['category_id'], isNull);
    expect(service.savedPayload!['stock_quantity'], 0);
    expect(service.savedPayload!['price'], 120000);
    expect(service.savedPayload!['cost_price'], isNull);
    expect(service.savedVariants, isEmpty);
    expect(service.savedPaths, isEmpty);
  });

  testWidgets('English-only name is accepted without Arabic or a category', (
    tester,
  ) async {
    final service = _EditorService();
    await _pump(tester, ProductEditorPage(service: service));
    await _enter(tester, 'English name (optional)', 'New shirt');
    await _enter(tester, 'Selling price (SYP)', '120000');
    await _tap(tester, 'Save product');
    expect(service.saves, 1);
    expect(service.savedPayload!['name_ar'], 'New shirt');
    expect(service.savedPayload!['name_en'], 'New shirt');
  });

  testWidgets(
    'private cost uses the same SYP units as selling price and allows a loss',
    (tester) async {
      final service = _EditorService();
      await _pump(tester, ProductEditorPage(service: service));
      await _enter(tester, 'Arabic name (or English)', 'قميص');
      await _enter(tester, 'Selling price (SYP)', '120000');
      await _enter(tester, 'Cost price (SYP, optional — admin only)', '144000');
      expect(find.text('Unit margin — admin only'), findsOneWidget);
      expect(
        tester.state<FormState>(find.byType(Form).first).validate(),
        isTrue,
      );
      await _tap(tester, 'Save product');
      expect(service.savedPayload!['cost_price'], 144000);
      expect(service.savedPayload!['price'], 120000);
    },
  );

  testWidgets('existing private cost loads and can explicitly be cleared', (
    tester,
  ) async {
    final service = _EditorService();
    final product = _product()..['product_costs'] = {'cost_price': 6};
    await _pump(tester, ProductEditorPage(service: service, product: product));
    final cost = _field('Cost price (SYP, optional — admin only)');
    expect(tester.widget<TextFormField>(cost).controller!.text, '6');
    await _enter(tester, 'Cost price (SYP, optional — admin only)', '');
    await _tap(tester, 'Save product');
    expect(service.savedPayload!.containsKey('cost_price'), isTrue);
    expect(service.savedPayload!['cost_price'], isNull);
  });

  testWidgets('stored SYP cost and selling price stay unchanged in editor', (
    tester,
  ) async {
    final service = _EditorService();
    final product = _product()
      ..['price'] = 120000
      ..['product_costs'] = {'cost_price': 72000};
    await _pump(tester, ProductEditorPage(service: service, product: product));
    expect(
      tester
          .widget<TextFormField>(_field('Selling price (SYP)'))
          .controller!
          .text,
      '120000',
    );
    expect(
      tester
          .widget<TextFormField>(
            _field('Cost price (SYP, optional — admin only)'),
          )
          .controller!
          .text,
      '72000',
    );
  });

  testWidgets('variant rows can be added, edited, deactivated, and removed', (
    tester,
  ) async {
    final service = _EditorService();
    service.pendingSave = Completer<AdminSaveResult>();
    await _pump(
      tester,
      ProductEditorPage(service: service, product: _product()),
    );
    await _tap(tester, 'Add size / color');
    await _enter(tester, 'Size (optional)', 'M');
    await _enter(tester, 'Color (optional)', 'Black');
    await _enter(tester, 'Variant inventory (optional)', '7');
    await _tap(tester, 'New variant');
    await _tap(tester, 'Save product');
    expect(service.saves, 1);
    expect(service.savedVariants!.single['size'], 'M');
    expect(service.savedVariants!.single['color'], 'Black');
    expect(service.savedVariants!.single['stock_quantity'], 7);
    expect(service.savedVariants!.single['is_active'], isFalse);
    expect(
      service.savedVariants!.single['id'],
      matches(RegExp(r'^[a-f0-9-]{36}$')),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    service.pendingSave!.complete(
      const AdminSaveResult(
        id: 'saved',
        cleanup: AdminCleanupResult(removed: 0, pending: false),
      ),
    );
    await tester.pump();
  });

  testWidgets('saving locks every field and prevents duplicate submit', (
    tester,
  ) async {
    final service = _EditorService();
    service.pendingSave = Completer<AdminSaveResult>();
    await _pump(
      tester,
      ProductEditorPage(service: service, product: _product()),
    );
    await _tap(tester, 'Save product');
    for (final field in tester.widgetList<TextFormField>(
      find.byType(TextFormField),
    )) {
      expect(field.enabled, isFalse);
    }
    expect(service.saves, 1);
    expect(service.savedPayload!.containsKey('currency'), isFalse);
    expect(find.text('Saving…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    service.pendingSave!.complete(
      const AdminSaveResult(
        id: 'saved',
        cleanup: AdminCleanupResult(removed: 0, pending: false),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved product images keep their gallery order in the draft', (
    tester,
  ) async {
    final service = _EditorService()
      ..pendingSave = Completer<AdminSaveResult>();
    final product = _product()
      ..['product_images'] = [
        {
          'storage_path': '11111111-1111-4111-8111-111111111111/first.jpg',
          'sort_order': 0,
        },
        {
          'storage_path': '11111111-1111-4111-8111-111111111111/second.png',
          'sort_order': 1,
        },
      ];
    await _pump(tester, ProductEditorPage(service: service, product: product));
    await _tap(tester, 'Save product');

    expect(
      service.savedImageOrder!
          .whereType<AdminStoredProductImage>()
          .map((image) => image.path)
          .toList(),
      [
        '11111111-1111-4111-8111-111111111111/first.jpg',
        '11111111-1111-4111-8111-111111111111/second.png',
      ],
    );
    await tester.pumpWidget(const SizedBox.shrink());
    service.pendingSave!.complete(
      const AdminSaveResult(
        id: 'saved',
        cleanup: AdminCleanupResult(removed: 0, pending: false),
      ),
    );
    await tester.pump();
  });

  testWidgets('image editor can return the original without changing it', (
    tester,
  ) async {
    final pixels = img.Image(width: 96, height: 72, numChannels: 4);
    pixels.setPixelRgba(20, 20, 180, 70, 30, 255);
    final source = AdminPickedImage.fromBytes(
      Uint8List.fromList(img.encodePng(pixels)),
      name: 'product.png',
      declaredMimeType: 'image/png',
    );
    AdminPickedImage? result;
    await _pump(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<AdminPickedImage>(
                  MaterialPageRoute(
                    builder: (_) => ProductImageEditorPage(source: source),
                  ),
                );
              },
              child: const Text('Open image editor'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open image editor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Use original image'), findsOneWidget);
    await tester.tap(find.text('Use original image'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(identical(result, source), isTrue);
    expect(img.decodeImage(source.bytes), isNotNull);
  });

  testWidgets('category errors have safe messages and a working retry', (
    tester,
  ) async {
    final service = _EditorService()..categoryFailure = true;
    await _pump(tester, ProductEditorPage(service: service));
    expect(find.text('internal database details'), findsNothing);
    expect(
      find.text('Unable to complete the operation. Please try again.'),
      findsOneWidget,
    );
    service.categoryFailure = false;
    await _tap(tester, 'Retry categories');
    await tester.pumpAndSettle();
    expect(
      find.text('Unable to complete the operation. Please try again.'),
      findsNothing,
    );
  });
}
