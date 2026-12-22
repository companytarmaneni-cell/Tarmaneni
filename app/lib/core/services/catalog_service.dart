import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/product.dart';

enum StoreCollection {
  deals('deals'),
  trending('trending');

  const StoreCollection(this.rpcValue);

  final String rpcValue;
}

class CatalogService {
  static const _productSelect =
      '*,product_images(storage_path,sort_order),product_variants(*)';

  final SupabaseClient db;
  CatalogService(this.db);

  Future<List<Map<String, dynamic>>> categories() async {
    final data = await db
        .from('categories')
        .select()
        .eq('is_active', true)
        .order('sort_order')
        .order('id');
    return data.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<List<Product>> products({
    String? categoryId,
    String query = '',
    int page = 0,
    int pageSize = 20,
  }) async {
    if (page < 0 || pageSize < 1 || pageSize > 100) {
      throw ArgumentError('invalid_pagination');
    }
    final data = await db
        .rpc(
          'search_products',
          params: {
            'p_query': query.trim(),
            'p_category_id': categoryId,
            'p_offset': page * pageSize,
            'p_limit': pageSize,
          },
        )
        .select(_productSelect);
    return data.map(Product.fromMap).toList();
  }

  Future<List<Product>> collectionProducts({
    required StoreCollection collection,
    String query = '',
    int page = 0,
    int pageSize = 20,
  }) async {
    if (page < 0 || pageSize < 1 || pageSize > 100) {
      throw ArgumentError('invalid_pagination');
    }
    final rawIds = await db.rpc(
      'store_collection_product_ids',
      params: {
        'p_collection': collection.rpcValue,
        'p_query': query.trim(),
        'p_offset': page * pageSize,
        'p_limit': pageSize,
      },
    );
    if (rawIds is! List) throw const FormatException('invalid_product_ids');
    final ids = rawIds.map((id) => id.toString()).toList(growable: false);
    if (ids.isEmpty) return <Product>[];

    final rows = await db
        .from('products')
        .select(_productSelect)
        .inFilter('id', ids)
        .eq('is_active', true);
    final byId = <String, Product>{};
    for (final row in rows) {
      final product = Product.fromMap(row);
      byId[product.id] = product;
    }
    return [
      for (final id in ids)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  Future<Product> product(String id) async {
    final data = await db
        .from('products')
        .select(_productSelect)
        .eq('id', id)
        .eq('is_active', true)
        .single();
    return Product.fromMap(data);
  }

  Future<Set<String>> favoriteIds() async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) return <String>{};
    final data = await db
        .from('favorites')
        .select('product_id')
        .eq('user_id', uid);
    if (db.auth.currentUser?.id != uid) return <String>{};
    return data.map((row) => row['product_id'] as String).toSet();
  }

  Future<void> setFavorite(String id, bool value) async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) throw StateError('authentication_required');
    if (value) {
      // Favorites intentionally grant INSERT/DELETE, not UPDATE. PostgreSQL
      // upsert requires UPDATE privileges even when inserting a new row.
      try {
        await db.from('favorites').insert({'user_id': uid, 'product_id': id});
      } on PostgrestException catch (error) {
        // Another device may have added the same favorite concurrently.
        if (error.code != '23505') rethrow;
      }
    } else {
      await db
          .from('favorites')
          .delete()
          .eq('user_id', uid)
          .eq('product_id', id);
    }
  }

  Future<bool> trackProductActivity(
    String id, {
    required String eventType,
    int quantity = 1,
  }) async {
    final result = await db.rpc(
      'track_product_activity',
      params: {
        'p_product_id': id,
        'p_event_type': eventType,
        'p_quantity': quantity,
      },
    );
    return result == true;
  }

  Future<List<Product>> favoriteProducts() async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) return <Product>[];
    final data = await db
        .from('favorites')
        .select('product:products!inner($_productSelect)')
        .eq('user_id', uid)
        .eq('product.is_active', true)
        .order('created_at', ascending: false);
    if (db.auth.currentUser?.id != uid) return <Product>[];
    return data
        .map(
          (row) =>
              Product.fromMap(Map<String, dynamic>.from(row['product'] as Map)),
        )
        .toList();
  }

  String imageUrl(String path) {
    final uri = Uri.tryParse(path);
    if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
      return path;
    }
    return db.storage.from('product-images').getPublicUrl(path);
  }
}
