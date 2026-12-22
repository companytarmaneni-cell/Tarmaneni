import 'model_parsing.dart';

class Product {
  final String id;
  final String categoryId;
  final String nameAr;
  final String nameEn;
  final String? descriptionAr;
  final String? descriptionEn;
  final double price;
  final double? salePrice;
  final int stock;
  final bool isActive;
  final bool isDemo;
  final List<String> imagePaths;
  final List<ProductVariant> variants;

  const Product({
    required this.id,
    required this.categoryId,
    required this.nameAr,
    required this.nameEn,
    this.descriptionAr,
    this.descriptionEn,
    required this.price,
    this.salePrice,
    required this.stock,
    this.isActive = true,
    this.isDemo = false,
    this.imagePaths = const [],
    this.variants = const [],
  });

  factory Product.fromMap(Map<String, dynamic> map) {
    final images = <({String path, int order, int index})>[];
    final rawImages = ModelParsing.list(
      map['product_images'] ?? map['image_paths'] ?? map['imagePaths'],
      'product_images',
    );
    for (var index = 0; index < rawImages.length; index++) {
      final raw = rawImages[index];
      if (raw is String) {
        if (raw.trim().isNotEmpty) {
          images.add((path: raw, order: index, index: index));
        }
      } else {
        final image = ModelParsing.map(raw, 'product_images');
        final path = ModelParsing.string(image['storage_path'], 'storage_path');
        if (path.trim().isNotEmpty) {
          images.add((
            path: path,
            order: ModelParsing.integer(
              image['sort_order'],
              'sort_order',
              fallback: 0,
            ),
            index: index,
          ));
        }
      }
    }
    images.sort((a, b) {
      final order = a.order.compareTo(b.order);
      return order != 0 ? order : a.index.compareTo(b.index);
    });

    return Product(
      id: ModelParsing.identifier(map['id'], 'id'),
      categoryId: ModelParsing.identifier(map['category_id'], 'category_id'),
      nameAr: ModelParsing.string(map['name_ar'], 'name_ar'),
      nameEn: ModelParsing.string(map['name_en'], 'name_en'),
      descriptionAr: ModelParsing.optionalString(
        map['description_ar'],
        'description_ar',
      ),
      descriptionEn: ModelParsing.optionalString(
        map['description_en'],
        'description_en',
      ),
      price: ModelParsing.nonnegativeNumber(map['price'], 'price'),
      salePrice: map['sale_price'] == null
          ? null
          : ModelParsing.nonnegativeNumber(map['sale_price'], 'sale_price'),
      stock: ModelParsing.stock(map['stock_quantity'] ?? map['stock']),
      isActive: ModelParsing.boolean(map['is_active'], 'is_active'),
      isDemo: map['is_demo'] == true,
      imagePaths: List.unmodifiable(images.map((image) => image.path)),
      // Do not drop inactive variants here: admin editing must retain them.
      // Customer queries are filtered by the backend's variant RLS policy.
      variants: List.unmodifiable(
        ModelParsing.list(
          map['product_variants'] ?? map['variants'],
          'variants',
        ).map(
          (value) => ProductVariant.fromMap(
            ModelParsing.map(value, 'product_variants'),
          ),
        ),
      ),
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'category_id': categoryId,
    'name_ar': nameAr,
    'name_en': nameEn,
    'description_ar': descriptionAr,
    'description_en': descriptionEn,
    'price': price,
    'sale_price': salePrice,
    'stock_quantity': stock,
    'is_active': isActive,
    'is_demo': isDemo,
    'product_images': [
      for (var index = 0; index < imagePaths.length; index++)
        {'storage_path': imagePaths[index], 'sort_order': index},
    ],
    'product_variants': variants.map((variant) => variant.toMap()).toList(),
  };

  String name(bool isArabic) => isArabic ? nameAr : nameEn;

  String description(bool isArabic) =>
      (isArabic ? descriptionAr : descriptionEn) ?? '';

  double get effectivePrice => salePrice ?? price;

  ProductVariant? availableVariant({String? preferredId}) {
    for (final variant in variants) {
      if (variant.id == preferredId && variant.isActive && variant.stock > 0) {
        return variant;
      }
    }
    for (final variant in variants) {
      if (variant.isActive && variant.stock > 0) return variant;
    }
    return null;
  }
}

class ProductVariant {
  final String id;
  final String productId;
  final String? size;
  final String? color;
  final String? sku;
  final int stock;
  final bool isActive;

  const ProductVariant({
    required this.id,
    required this.productId,
    this.size,
    this.color,
    this.sku,
    required this.stock,
    this.isActive = true,
  });

  factory ProductVariant.fromMap(Map<String, dynamic> map) => ProductVariant(
    id: ModelParsing.identifier(map['id'], 'id'),
    productId: ModelParsing.identifier(map['product_id'], 'product_id'),
    size: ModelParsing.optionalString(map['size'], 'size'),
    color: ModelParsing.optionalString(map['color'], 'color'),
    sku: ModelParsing.optionalString(map['sku'], 'sku'),
    stock: ModelParsing.stock(map['stock_quantity'] ?? map['stock']),
    isActive: ModelParsing.boolean(map['is_active'], 'is_active'),
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'product_id': productId,
    'size': size,
    'color': color,
    'sku': sku,
    'stock_quantity': stock,
    'is_active': isActive,
  };

  String label(bool isArabic) {
    final parts = [
      size,
      color,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).toList();
    if (parts.isNotEmpty) return parts.join(' / ');
    if (sku != null && sku!.trim().isNotEmpty) return sku!;
    return isArabic ? 'خيار المنتج' : 'Product option';
  }
}
