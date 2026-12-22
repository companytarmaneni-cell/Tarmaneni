import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/cart_item.dart';
import 'package:lvc_tarmani/core/state/cart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late CartController cart;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    cart = CartController(prefs);
    await cart.loadForUser('alice');
  });
  tearDown(() => cart.dispose());

  test('items are unmodifiable; count counts quantities not lines', () async {
    await cart.add(testProduct(), quantity: 2);
    await cart.add(testProduct(id: 'other'), quantity: 3);
    expect(cart.items.length, 2);
    expect(cart.count, 5);
    expect(() => cart.items.clear(), throwsUnsupportedError);
  });

  test('guest cannot add and logout immediately clears visible cart', () async {
    await cart.add(testProduct());
    final logout = cart.loadForUser(null);
    expect(cart.userId, isNull);
    expect(cart.items, isEmpty);
    expect(() => cart.add(testProduct()), throwsStateError);
    await logout;
    await cart.clear();
    await cart.loadForUser('alice');
    expect(cart.count, 1);
  });

  test(
    'readiness waiter follows the newly authenticated cart identity',
    () async {
      await cart.loadForUser(null);
      final ready = cart.waitUntilReadyForUser('bob');
      await Future<void>.delayed(Duration.zero);
      expect(cart.userId, isNull);

      await cart.loadForUser('bob');
      await ready;
      expect(cart.userId, 'bob');
    },
  );

  test(
    'add merges quantities and rejects exceeding current product stock',
    () async {
      await cart.add(testProduct(), quantity: 2);
      await cart.add(testProduct(), quantity: 3);
      expect(cart.items.single.quantity, 5);
      expect(() => cart.add(testProduct()), throwsStateError);
      expect(
        () => cart.setQuantity(cart.items.single.key, 6),
        throwsStateError,
      );
      expect(cart.items.single.quantity, 5);
      expect(
        () => cart.add(testProduct(stock: 0, id: 'empty')),
        throwsStateError,
      );
    },
  );

  test(
    'zero removes but negative and above-server-limit quantities reject',
    () async {
      await cart.add(testProduct(stock: 2000));
      final key = cart.items.single.key;
      expect(() => cart.add(testProduct(), quantity: 0), throwsArgumentError);
      expect(() => cart.setQuantity(key, -1), throwsArgumentError);
      expect(() => cart.setQuantity(key, 1001), throwsArgumentError);
      await cart.setQuantity(key, 1000);
      expect(cart.count, 1000);
      await cart.setQuantity(key, 0);
      expect(cart.items, isEmpty);
    },
  );

  test('inactive product and omitted variant are rejected', () {
    expect(() => cart.add(testProduct(isActive: false)), throwsStateError);
    expect(
      () => cart.add(testProduct(variants: [testVariant()])),
      throwsStateError,
    );
    expect(
      () => cart.add(testProduct(variants: [testVariant(isActive: false)])),
      throwsStateError,
    );
  });

  test('wrong-product, inactive and absent variants are rejected', () {
    final active = testVariant();
    final product = testProduct(variants: [active]);
    expect(
      () => cart.add(product, variant: testVariant(productId: 'other')),
      throwsStateError,
    );
    expect(
      () => cart.add(product, variant: testVariant(isActive: false)),
      throwsStateError,
    );
    expect(
      () => cart.add(product, variant: testVariant(id: 'missing')),
      throwsStateError,
    );
    final archived = testProduct(variants: [testVariant(isActive: false)]);
    expect(() => cart.add(archived, variant: active), throwsStateError);
  });

  test(
    'variant stock is canonical, not product aggregate or supplied stock',
    () async {
      final variant = testVariant(stock: 2);
      final product = testProduct(stock: 0, variants: [variant]);
      await cart.add(product, variant: testVariant(stock: 999), quantity: 2);
      expect(cart.items.single.stock, 2);
      expect(
        () => cart.add(product, variant: testVariant(stock: 999)),
        throwsStateError,
      );
      expect(
        () => cart.setQuantity(cart.items.single.key, 3),
        throwsStateError,
      );
    },
  );

  test('latest product snapshot refreshes existing price and stock', () async {
    await cart.add(testProduct(price: 10));
    await cart.add(testProduct(price: 20, stock: 2));
    expect(cart.items.single.product.price, 20);
    expect(cart.items.single.stock, 2);
    expect(cart.items.single.quantity, 2);
  });

  test('a product gaining variants replaces the old direct line', () async {
    await cart.add(testProduct());
    final variant = testVariant();
    await cart.add(testProduct(variants: [variant]), variant: variant);
    expect(cart.items.length, 1);
    expect(cart.items.single.variant!.id, variant.id);
  });

  test(
    'new snapshot prunes removed variants and clamps reduced stock',
    () async {
      final first = testVariant(stock: 5);
      final second = testVariant(id: 'variant-2', stock: 5);
      final third = testVariant(id: 'variant-3', stock: 5);
      final original = testProduct(variants: [first, second, third]);
      await cart.add(original, variant: first, quantity: 4);
      await cart.add(original, variant: second);
      await cart.add(original, variant: third);
      final reduced = testVariant(stock: 2);
      await cart.add(testProduct(variants: [reduced, second]), variant: second);
      expect(cart.items.length, 2);
      expect(cart.items.first.quantity, 2);
      expect(cart.count, 4);
    },
  );

  test(
    'queued writes and account changes preserve both account carts',
    () async {
      final firstWrite = cart.add(testProduct(), quantity: 2);
      final secondWrite = cart.setQuantity(cart.items.single.key, 3);
      final switchUser = cart.loadForUser('bob');
      expect(cart.items, isEmpty);
      expect(cart.userId, 'bob');
      expect(() => cart.add(testProduct()), throwsStateError);
      await Future.wait([firstWrite, secondWrite, switchUser]);
      await cart.add(testProduct(id: 'bobs-product'), quantity: 4);
      await cart.loadForUser('alice');
      expect(cart.items.single.product.id, 'product-1');
      expect(cart.count, 3);
      await cart.clear();
      await cart.loadForUser('bob');
      expect(cart.items.single.product.id, 'bobs-product');
      expect(cart.count, 4);
      final restarted = CartController(prefs);
      await restarted.loadForUser('bob');
      expect(restarted.count, 4);
      restarted.dispose();
    },
  );

  test('rapid competing loads never restore another identity', () async {
    await cart.add(testProduct(), quantity: 2);
    await Future.wait([
      cart.loadForUser('bob'),
      cart.loadForUser('alice'),
      cart.loadForUser('carol'),
    ]);
    expect(cart.userId, 'carol');
    expect(cart.items, isEmpty);
    await cart.loadForUser('alice');
    expect(cart.count, 2);
  });

  test(
    'corrupt and wrongly typed local cart preferences restore empty',
    () async {
      await prefs.setString('cart.v1.corrupt', '{broken JSON');
      await cart.loadForUser('corrupt');
      expect(cart.items, isEmpty);
      await prefs.setInt('cart.v1.wrong-type', 4);
      await cart.loadForUser('wrong-type');
      expect(cart.items, isEmpty);
    },
  );

  test(
    'malformed saved lines are skipped and duplicates do not double-count',
    () async {
      final item = CartItem(product: testProduct(), quantity: 2).toMap();
      final crossProduct = CartItem(
        product: testProduct(),
        variant: testVariant(productId: 'wrong'),
        quantity: 1,
      ).toMap();
      await prefs.setString(
        'cart.v1.saved',
        jsonEncode({
          'version': 1,
          'items': [
            null,
            {},
            item,
            item,
            crossProduct,
            CartItem(product: testProduct(id: 'huge'), quantity: 1001).toMap(),
          ],
        }),
      );
      await cart.loadForUser('saved');
      expect(cart.count, 2);
      expect(cart.items.length, 1);
    },
  );

  test(
    'stale restored snapshots remain visible but unavailable mutations reject',
    () async {
      final item = CartItem(
        product: testProduct(isActive: false, stock: 0),
        quantity: 2,
      );
      await prefs.setString('cart.v1.stale', jsonEncode([item.toMap()]));
      await cart.loadForUser('stale');
      expect(cart.count, 2);
      expect(
        () => cart.setQuantity(cart.items.single.key, 1),
        throwsStateError,
      );
      await cart.remove(cart.items.single.key);
      expect(cart.items, isEmpty);
    },
  );

  test('subtotal uses sale prices directly as SYP', () async {
    await cart.add(testProduct(price: 10, salePrice: 5), quantity: 2);
    await cart.add(testProduct(id: 'second', price: 80000));
    expect(cart.subtotal(), 80010);
  });

  test(
    'listener-triggered logout cannot redirect the captured cart write',
    () async {
      Future<void>? logout;
      void listener() {
        if (cart.userId == 'alice' && cart.count > 0) {
          cart.removeListener(listener);
          logout = cart.loadForUser(null);
        }
      }

      cart.addListener(listener);
      await cart.add(testProduct(), quantity: 2);
      await logout;
      expect(cart.userId, isNull);
      expect(cart.items, isEmpty);
      await cart.loadForUser('alice');
      expect(cart.count, 2);
    },
  );
}
