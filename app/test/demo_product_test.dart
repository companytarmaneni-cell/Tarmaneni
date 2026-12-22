import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/product.dart';

void main() {
  const productId = '11111111-1111-4111-8111-111111111111';
  const categoryId = '22222222-2222-4222-8222-222222222222';

  final productRow = <String, dynamic>{
    'id': productId,
    'category_id': categoryId,
    'name_ar': 'قميص تجريبي',
    'name_en': 'Demo shirt',
    'price': 20,
    'stock_quantity': 5,
    'is_active': true,
  };

  test('demo flag is read and written', () {
    final product = Product.fromMap({...productRow, 'is_demo': true});

    expect(product.isDemo, isTrue);
    expect(product.toMap()['is_demo'], isTrue);
  });

  test('missing demo flag defaults to a regular product', () {
    final product = Product.fromMap(productRow);

    expect(product.isDemo, isFalse);
    expect(product.toMap()['is_demo'], isFalse);
  });
}
