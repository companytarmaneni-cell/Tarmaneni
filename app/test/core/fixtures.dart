import 'package:lvc_tarmani/core/models/product.dart';

Product testProduct({
  String id = 'product-1',
  int stock = 5,
  double price = 10,
  double? salePrice,
  bool isActive = true,
  List<ProductVariant> variants = const [],
}) => Product(
  id: id,
  categoryId: 'category-1',
  nameAr: 'قميص',
  nameEn: 'Shirt',
  descriptionAr: 'وصف',
  descriptionEn: 'Description',
  price: price,
  salePrice: salePrice,
  stock: stock,
  isActive: isActive,
  imagePaths: const ['product-1/front.jpg', 'product-1/back.jpg'],
  variants: variants,
);

ProductVariant testVariant({
  String id = 'variant-1',
  String productId = 'product-1',
  int stock = 3,
  bool isActive = true,
}) => ProductVariant(
  id: id,
  productId: productId,
  size: 'M',
  color: 'Black',
  sku: 'SHIRT-M',
  stock: stock,
  isActive: isActive,
);
