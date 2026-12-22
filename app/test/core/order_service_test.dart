import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/cart_item.dart';
import 'package:lvc_tarmani/core/services/order_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fixtures.dart';

void main() {
  test(
    'new checkout RPC sends fixed SYP and only product identity/quantity',
    () async {
      Map<String, dynamic>? captured;
      String? function;
      final db = SupabaseClient(
        'https://unit.invalid',
        'unit-anon-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      final service = OrderService(
        db,
        hasAuthenticatedUser: () => true,
        rpc: (name, params) async {
          function = name;
          captured = params;
          return {'id': 'order-1', 'currency': 'SYP', 'total': 250000};
        },
      );

      final response = await service.placeOrder(
        requestId: 'request-1',
        items: [CartItem(product: testProduct(price: 125000), quantity: 2)],
        customerName: 'Customer',
        phone: '+963 900000000',
        address: 'A sufficiently detailed address',
      );

      expect(function, 'place_order');
      expect(captured!['p_currency'], 'SYP');
      expect(captured!['p_items'], [
        {'product_id': 'product-1', 'variant_id': null, 'quantity': 2},
      ]);
      expect(captured!.keys, isNot(contains('p_total')));
      expect(captured!.keys, isNot(contains('p_delivery_fee')));
      expect(response['currency'], 'SYP');
      await db.dispose();
    },
  );
}
