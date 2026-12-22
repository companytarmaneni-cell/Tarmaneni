import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:lvc_tarmani/core/state/cart_controller.dart';
import 'package:lvc_tarmani/features/cart/cart_page.dart';
import 'package:lvc_tarmani/core/widgets/store_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cart and checkout use direct SYP product totals without delivery fees',
    () async {
      SharedPreferences.setMockInitialValues({'currency': 'USD'});
      final preferences = await SharedPreferences.getInstance();
      final settings = AppSettings(preferences);
      final cart = CartController(preferences);
      await cart.loadForUser('customer');
      await cart.add(testProduct(price: 120000, salePrice: 90000), quantity: 2);
      await cart.add(testProduct(id: 'second', price: 45000));

      final itemsSubtotal = cart.subtotal();
      expect(itemsSubtotal, 225000);
      expect(computeSypCheckoutTotal(itemsSubtotal), itemsSubtotal);
      expect(computeSypCheckoutTotal(double.nan), isNull);
      expect(computeSypCheckoutTotal(-1), isNull);
      expect(displayMoney(itemsSubtotal, false), '225,000 SYP');
      expect(settings.isArabic, isTrue);
      expect(preferences.getString('currency'), 'USD');

      cart.dispose();
      settings.dispose();
    },
  );

  test(
    'legacy non-SYP order snapshot is never converted to a numeric SYP amount',
    () {
      const historicalAmount = 123.45;
      expect(
        formatStoredOrderMoney(historicalAmount, 'USD', false),
        'Historical order in a previous currency; contact the store for its amount.',
      );
      expect(
        formatStoredOrderMoney(historicalAmount, 'EUR', true),
        'طلب سابق محفوظ بعملة قديمة؛ تواصل مع المتجر لمعرفة قيمته',
      );
    },
  );
}
