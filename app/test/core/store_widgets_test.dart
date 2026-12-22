import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/product.dart';
import 'package:lvc_tarmani/core/widgets/store_widgets.dart';
import 'package:lvc_tarmani/features/home/store_home_sections.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'current money formatting groups direct SYP values without conversion',
    () {
      expect(displayMoney(123456.78, false), '123,456.78 SYP');
      expect(displayMoney(80000, false), '80,000 SYP');
      expect(displayMoney(0, false), '0 SYP');
      expect(displayMoney(1234.5, true), contains('ل.س'));
      expect(displayMoney(1234.5, true), isNot(contains('USD')));
      for (final invalid in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(displayMoney(invalid, false), 'Price temporarily unavailable');
      }
    },
  );

  test('historical SYP snapshots display directly without a rate', () {
    expect(formatStoredOrderMoney(123456.78, 'SYP', false), '123,456.78 SYP');
    expect(formatStoredOrderMoney('10000', 'SYP', false), '10,000 SYP');
    expect(formatStoredOrderMoney(0, 'SYP', true), contains('ل.س'));
    expect(formatStoredOrderMoney(null, 'SYP', false), unavailablePrice(false));
  });

  test(
    'historical non-SYP snapshots are left untouched and hidden from display',
    () {
      for (final code in ['USD', 'EUR', 'ILS', null]) {
        expect(
          formatStoredOrderMoney(123.45, code, false),
          'Historical order in a previous currency; contact the store for its amount.',
        );
        expect(
          formatStoredOrderMoney(123.45, code, true),
          'طلب سابق محفوظ بعملة قديمة؛ تواصل مع المتجر لمعرفة قيمته',
        );
        expect(
          formatStoredOrderMoney(123.45, code, false),
          isNot(contains('123')),
        );
      }
    },
  );

  testWidgets('product card shows the stored SYP price directly', (
    tester,
  ) async {
    final product = Product.fromMap({
      ...testProduct(price: 100000, salePrice: 80000).toMap(),
      'product_images': [],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 420,
            child: StoreProductCard(
              product: product,
              isArabic: false,
              isFavorite: false,
              favoriteBusy: false,
              onFavorite: () {},
              onOpen: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('80,000 SYP'), findsOneWidget);
    expect(find.text('100,000 SYP'), findsOneWidget);
    expect(find.textContaining('USD'), findsNothing);
    expect(find.textContaining(r'$'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
