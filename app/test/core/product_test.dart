import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/cart_item.dart';
import 'package:lvc_tarmani/core/models/product.dart';

import 'fixtures.dart';

void main() {
  test(
    'DB images sort numerically and equal positions preserve input order',
    () {
      final map = testProduct().toMap();
      map['product_images'] = [
        {'storage_path': 'third.jpg', 'sort_order': 8},
        {'storage_path': 'first.jpg', 'sort_order': '1'},
        {'storage_path': 'second.jpg', 'sort_order': 1},
        {'storage_path': 'zero.jpg'},
        {'storage_path': '   ', 'sort_order': -1},
      ];
      expect(Product.fromMap(map).imagePaths, [
        'zero.jpg',
        'first.jpg',
        'second.jpg',
        'third.jpg',
      ]);
    },
  );

  test('product and all variant fields survive JSON map round trip', () {
    final original = testProduct(
      salePrice: 7.5,
      variants: [testVariant(isActive: false)],
    );
    final decoded = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(original.toMap())) as Map,
    );
    final restored = Product.fromMap(decoded);
    expect(restored.toMap(), original.toMap());
    expect(restored.name(true), 'قميص');
    expect(restored.name(false), 'Shirt');
    expect(restored.description(true), 'وصف');
    expect(restored.description(false), 'Description');
    expect(restored.effectivePrice, 7.5);
    expect(restored.toMap().containsKey('currency'), isFalse);
    expect(restored.variants.single.isActive, isFalse);
    expect(() => restored.imagePaths.add('bad'), throwsUnsupportedError);
    expect(() => restored.variants.clear(), throwsUnsupportedError);
  });

  test('available variant selection skips sold-out/inactive options', () {
    final firstInStock = testVariant(id: 'in-stock-1', stock: 2);
    final preferredInStock = testVariant(id: 'in-stock-2', stock: 4);
    final product = testProduct(
      variants: [
        testVariant(id: 'sold-out', stock: 0),
        testVariant(id: 'inactive', stock: 8, isActive: false),
        firstInStock,
        preferredInStock,
      ],
    );

    expect(product.availableVariant()?.id, firstInStock.id);
    expect(
      product.availableVariant(preferredId: preferredInStock.id)?.id,
      preferredInStock.id,
    );
    expect(
      testProduct(variants: [testVariant(stock: 0)]).availableVariant(),
      isNull,
    );
  });

  test('currency-free product schema parses numeric strings without casts', () {
    final map = testProduct().toMap()
      ..remove('description_ar')
      ..remove('description_en')
      ..remove('is_active')
      ..remove('product_images')
      ..remove('product_variants')
      ..['price'] = '12.50'
      ..['stock_quantity'] = '4';
    final product = Product.fromMap(map);
    expect(product.price, 12.5);
    expect(product.stock, 4);
    expect(product.toMap().containsKey('currency'), isFalse);
    expect(product.isActive, isTrue);
    expect(product.imagePaths, isEmpty);
    expect(product.variants, isEmpty);
    expect(product.description(true), '');
  });

  test('persisted imagePaths and variants aliases parse', () {
    final map = testProduct().toMap()
      ..remove('product_images')
      ..remove('product_variants')
      ..['imagePaths'] = ['front.jpg', 'back.jpg']
      ..['variants'] = [testVariant().toMap()];
    final parsed = Product.fromMap(map);
    expect(parsed.imagePaths, ['front.jpg', 'back.jpg']);
    expect(parsed.variants.single.stock, 3);
  });

  test('malformed prices, stocks and identities fail safely', () {
    for (final invalid in [-1, 'NaN', double.infinity, 'not a price']) {
      final map = testProduct().toMap()..['price'] = invalid;
      expect(() => Product.fromMap(map), throwsFormatException);
    }
    for (final invalid in [-1, 2.5, 'NaN']) {
      final map = testProduct().toMap()..['stock_quantity'] = invalid;
      expect(() => Product.fromMap(map), throwsFormatException);
    }
    expect(
      () => Product.fromMap(testProduct().toMap()..['id'] = ''),
      throwsFormatException,
    );
  });

  test('variant label uses available attributes and localized fallback', () {
    expect(testVariant().label(false), 'M / Black');
    const empty = ProductVariant(id: 'v', productId: 'p', stock: 0);
    expect(empty.label(true), 'خيار المنتج');
    expect(empty.label(false), 'Product option');
  });

  test('cart item snapshot round trip and exact RPC request shape', () {
    final variant = testVariant();
    final item = CartItem(
      product: testProduct(variants: [variant]),
      variant: variant,
      quantity: 2,
    );
    final restored = CartItem.fromMap(item.toMap());
    expect(restored.toMap(), item.toMap());
    expect(restored.key, item.key);
    expect(restored.stock, 3);
    expect(restored.toRequest(), {
      'product_id': 'product-1',
      'variant_id': 'variant-1',
      'quantity': 2,
    });
    expect(CartItem(product: testProduct(), quantity: 1).toRequest(), {
      'product_id': 'product-1',
      'variant_id': null,
      'quantity': 1,
    });
  });

  test('cart snapshot rejects variant belonging to another product', () {
    final item = CartItem(
      product: testProduct(),
      variant: testVariant(productId: 'other'),
      quantity: 1,
    );
    expect(() => CartItem.fromMap(item.toMap()), throwsFormatException);
  });
}
