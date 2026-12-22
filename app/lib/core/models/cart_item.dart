import 'model_parsing.dart';
import 'product.dart';

class CartItem {
  final Product product;
  final ProductVariant? variant;
  final int quantity;

  const CartItem({required this.product, this.variant, required this.quantity});

  String get key => '${product.id}:${variant?.id ?? 'base'}';

  int get stock => variant?.stock ?? product.stock;

  factory CartItem.fromMap(Map<String, dynamic> map) {
    final product = Product.fromMap(
      ModelParsing.map(map['product'], 'product'),
    );
    final variant = map['variant'] == null
        ? null
        : ProductVariant.fromMap(ModelParsing.map(map['variant'], 'variant'));
    final quantity = ModelParsing.integer(map['quantity'], 'quantity');
    if (quantity < 1) throw const FormatException('Invalid quantity');
    if (variant != null && variant.productId != product.id) {
      throw const FormatException('variant_product_mismatch');
    }
    return CartItem(product: product, variant: variant, quantity: quantity);
  }

  Map<String, dynamic> toMap() => {
    'product': product.toMap(),
    'variant': variant?.toMap(),
    'quantity': quantity,
  };

  Map<String, dynamic> toRequest() => {
    'product_id': product.id,
    'variant_id': variant?.id,
    'quantity': quantity,
  };
}
