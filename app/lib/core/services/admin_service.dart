import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

const maxAdminImageBytes = 5 * 1024 * 1024;
const maxAdminProductImages = 6;

enum AdminImageProblem { tooLarge, unsupported, tooMany }

class AdminImageException implements Exception {
  const AdminImageException(this.problem);
  final AdminImageProblem problem;
}

/// Bytes work on Android, iOS, and web; never depend on a local File path.
class AdminPickedImage {
  const AdminPickedImage._(
    this.bytes,
    this.mimeType,
    this.extension,
    this.name,
  );

  final Uint8List bytes;
  final String mimeType;
  final String extension;
  final String name;

  factory AdminPickedImage.fromBytes(
    Uint8List bytes, {
    required String name,
    String? declaredMimeType,
  }) {
    if (bytes.length > maxAdminImageBytes) {
      throw const AdminImageException(AdminImageProblem.tooLarge);
    }
    String? mime;
    String? extension;
    if (bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      mime = 'image/jpeg';
      extension = 'jpg';
    } else if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0d &&
        bytes[5] == 0x0a &&
        bytes[6] == 0x1a &&
        bytes[7] == 0x0a) {
      mime = 'image/png';
      extension = 'png';
    } else if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      mime = 'image/webp';
      extension = 'webp';
    }
    final declared = declaredMimeType?.split(';').first.trim().toLowerCase();
    if (mime == null ||
        extension == null ||
        (declared != null && declared.isNotEmpty && declared != mime)) {
      throw const AdminImageException(AdminImageProblem.unsupported);
    }
    return AdminPickedImage._(Uint8List.fromList(bytes), mime, extension, name);
  }
}

sealed class AdminProductImageInput {
  const AdminProductImageInput();
}

class AdminStoredProductImage extends AdminProductImageInput {
  const AdminStoredProductImage(this.path);
  final String path;
}

class AdminNewProductImage extends AdminProductImageInput {
  const AdminNewProductImage(this.image);
  final AdminPickedImage image;
}

class AdminProductPage {
  const AdminProductPage({required this.products, required this.hasMore});
  final List<Map<String, dynamic>> products;
  final bool hasMore;
}

class AdminCleanupResult {
  const AdminCleanupResult({required this.removed, required this.pending});
  final int removed;
  final bool pending;
}

class AdminSaveResult {
  const AdminSaveResult({required this.id, required this.cleanup});
  final String id;
  final AdminCleanupResult cleanup;
}

class AdminService {
  AdminService(this.db);

  final SupabaseClient db;
  static const _bucket = 'product-images';
  static const _uuid = Uuid();
  static const _localCleanupKey = 'lvc_admin_orphan_upload_cleanup_v1';
  final Set<String> _uncommittedCleanup = {};

  String newId() => _uuid.v4();

  Future<bool> isAdmin() async {
    final uid = db.auth.currentUser?.id;
    if (uid == null) return false;
    final row = await db
        .from('profiles')
        .select('role')
        .eq('id', uid)
        .maybeSingle();
    return db.auth.currentUser?.id == uid && row?['role'] == 'admin';
  }

  Future<List<Map<String, dynamic>>> categories() async {
    final data = await db
        .from('categories')
        .select('id,name_ar,name_en,is_active')
        .eq('is_active', true)
        .order('sort_order');
    return List<Map<String, dynamic>>.from(data);
  }

  Future<int> demoDataCount() async {
    if (!await isAdmin()) throw StateError('forbidden');
    final rows = await db
        .from('products')
        .select('id')
        .eq('is_demo', true)
        .limit(20);
    return rows.length;
  }

  Future<int> seedDemoData() async {
    if (!await isAdmin()) throw StateError('forbidden');
    final result = await db.rpc('admin_seed_demo_data');
    if (result is! num) throw const FormatException('invalid_demo_count');
    return result.toInt();
  }

  Future<int> deleteDemoData() async {
    if (!await isAdmin()) throw StateError('forbidden');
    final result = await db.rpc('admin_delete_demo_data');
    if (result is! num) throw const FormatException('invalid_demo_count');
    return result.toInt();
  }

  Future<AdminProductPage> products({int page = 0, int pageSize = 20}) async {
    if (page < 0 || pageSize < 1 || pageSize > 50) {
      throw ArgumentError('Invalid pagination');
    }
    final offset = page * pageSize;
    // Unlike the public search RPC this includes archived products for admins.
    // Fetch one look-ahead row, never the entire catalog.
    final data = await db
        .from('products')
        .select(
          '*,product_images(storage_path,sort_order),product_variants(*),product_costs(cost_price)',
        )
        .order('created_at', ascending: false)
        .order('id')
        .range(offset, offset + pageSize);
    final rows = List<Map<String, dynamic>>.from(data);
    return AdminProductPage(
      products: rows.take(pageSize).toList(),
      hasMore: rows.length > pageSize,
    );
  }

  Future<Map<String, dynamic>> product(String id) async => await db
      .from('products')
      .select(
        '*,product_images(storage_path,sort_order),product_variants(*),product_costs(cost_price)',
      )
      .eq('id', id)
      .single();

  String imageUrl(String path) => db.storage.from(_bucket).getPublicUrl(path);

  Future<Uint8List> downloadImageBytes(String path) async =>
      await db.storage.from(_bucket).download(path);

  static List<String> imagePaths(Map<String, dynamic> product) {
    final images = List<Map<String, dynamic>>.from(
      product['product_images'] as List? ?? [],
    );
    images.sort(
      (a, b) => ((a['sort_order'] as num?)?.toInt() ?? 0).compareTo(
        (b['sort_order'] as num?)?.toInt() ?? 0,
      ),
    );
    return images.map((image) => image['storage_path'] as String).toList();
  }

  /// Only administrative queries request this private, RLS-protected relation.
  static double? costPrice(Map<String, dynamic> product) {
    final relation = product['product_costs'];
    final row = relation is Map
        ? relation
        : relation is List && relation.isNotEmpty && relation.first is Map
        ? relation.first as Map
        : null;
    final raw = row?['cost_price'];
    return raw == null ? null : double.tryParse('$raw');
  }

  static List<Map<String, dynamic>> variants(Map<String, dynamic> product) =>
      List<Map<String, dynamic>>.from(
        product['product_variants'] as List? ?? [],
      );

  Future<AdminSaveResult> saveProduct({
    required String productId,
    required Map<String, dynamic> payload,
    required List<Map<String, dynamic>> variants,
    required List<String> existingImagePaths,
    List<AdminPickedImage> newImages = const [],
    List<AdminProductImageInput>? imageOrder,
  }) async {
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(productId)) {
      throw ArgumentError('Product id must be a UUID');
    }
    final orderedInputs =
        imageOrder ??
        [
          ...existingImagePaths.map(AdminStoredProductImage.new),
          ...newImages.map(AdminNewProductImage.new),
        ];
    if (orderedInputs.length > maxAdminProductImages) {
      throw const AdminImageException(AdminImageProblem.tooMany);
    }
    final orderedStoredPaths = orderedInputs
        .whereType<AdminStoredProductImage>()
        .map((image) => image.path)
        .toList();
    if (orderedStoredPaths.toSet().length != orderedStoredPaths.length ||
        orderedStoredPaths.any((path) => !path.startsWith('$productId/'))) {
      throw ArgumentError('Invalid existing image paths');
    }
    final uploaded = <String>[];
    final orderedPaths = <String>[];
    dynamic savedId;
    try {
      for (final input in orderedInputs) {
        if (input is AdminStoredProductImage) {
          orderedPaths.add(input.path);
        } else if (input is AdminNewProductImage) {
          final image = input.image;
          // Revalidate mutable bytes before upload, not just when picking.
          final checked = AdminPickedImage.fromBytes(
            image.bytes,
            name: image.name,
            declaredMimeType: image.mimeType,
          );
          final path = '$productId/${_uuid.v4()}.${checked.extension}';
          // Include uncertain uploads in cleanup if the HTTP response is lost.
          uploaded.add(path);
          await db.storage
              .from(_bucket)
              .uploadBinary(
                path,
                checked.bytes,
                fileOptions: FileOptions(
                  contentType: checked.mimeType,
                  upsert: false,
                ),
              );
          orderedPaths.add(path);
        } else {
          throw ArgumentError('Unknown product image input');
        }
      }
      savedId = await db.rpc(
        'admin_save_product',
        params: {
          'p_product_id': productId,
          'p_payload': payload,
          'p_variants': variants,
          'p_image_paths': orderedPaths,
        },
      );
    } catch (error, stack) {
      // Never mask the transaction error or remove previously referenced paths.
      try {
        await _cleanupUncommitted(uploaded);
      } catch (_) {
        // Already retained in memory; storage/preferences may be unavailable.
      }
      Error.throwWithStackTrace(error, stack);
    }
    // Outside the rollback scope: cleanup failure must never delete new images
    // belonging to a committed product or report that the database save failed.
    AdminCleanupResult cleanup;
    try {
      cleanup = await retryCleanup();
    } catch (_) {
      cleanup = const AdminCleanupResult(removed: 0, pending: true);
    }
    return AdminSaveResult(
      id: savedId is String ? savedId : productId,
      cleanup: cleanup,
    );
  }

  Future<AdminCleanupResult> deleteProduct(String productId) async {
    // The RPC rejects unsettled orders and enqueues image paths atomically.
    final result = await db.rpc(
      'admin_delete_product',
      params: {'p_product_id': productId},
    );
    final paths = List<String>.from(result as List? ?? []);
    _uncommittedCleanup.addAll(paths);
    return retryCleanup();
  }

  Future<AdminSaveResult> setProductActive(
    String productId,
    bool active,
  ) async {
    final row = await product(productId);
    return saveProduct(
      productId: productId,
      payload: {
        'category_id': row['category_id'],
        'name_ar': row['name_ar'],
        'name_en': row['name_en'],
        'description_ar': row['description_ar'],
        'description_en': row['description_en'],
        'price': row['price'],
        'sale_price': row['sale_price'],
        'sku': row['sku'],
        'stock_quantity': row['stock_quantity'],
        'is_active': active,
      },
      variants: variants(row)
          .map(
            (variant) => {
              'id': variant['id'],
              'size': variant['size'],
              'color': variant['color'],
              'sku': variant['sku'],
              'stock_quantity': variant['stock_quantity'],
              'is_active': variant['is_active'] ?? true,
            },
          )
          .toList(),
      existingImagePaths: imagePaths(row),
    );
  }

  Future<void> _cleanupUncommitted(List<String> paths) async {
    if (paths.isEmpty) return;
    _uncommittedCleanup.addAll(paths);
    await _loadLocalCleanup();
    await _persistLocalCleanup();
    // The backend queue only grants SELECT/DELETE. Failed uncommitted uploads
    // are persisted locally; committed removals remain in the server queue.
    await retryCleanup();
  }

  Future<void> _loadLocalCleanup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _uncommittedCleanup.addAll(prefs.getStringList(_localCleanupKey) ?? []);
    } catch (_) {
      // Keep the current in-memory fallback if the platform is unavailable.
    }
  }

  Future<void> _persistLocalCleanup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_localCleanupKey, _uncommittedCleanup.toList());
    } catch (_) {
      // The server queue is still authoritative for committed deletions.
    }
  }

  Future<AdminCleanupResult> retryCleanup() async {
    await _loadLocalCleanup();
    try {
      if (!await isAdmin()) {
        return const AdminCleanupResult(removed: 0, pending: true);
      }
    } catch (_) {
      return const AdminCleanupResult(removed: 0, pending: true);
    }
    var unavailable = false;
    final paths = <String>{..._uncommittedCleanup};
    try {
      final rows = await db
          .from('storage_cleanup_queue')
          .select('path')
          .order('created_at')
          .limit(100);
      paths.addAll(rows.map((row) => row['path'] as String));
    } catch (_) {
      unavailable = true;
    }
    var removed = 0;
    for (final path in paths.take(100)) {
      try {
        if (_uncommittedCleanup.contains(path)) {
          // A network error can hide a committed RPC response. Never remove an
          // orphan candidate that the successful transaction actually attached.
          final references = await db
              .from('product_images')
              .select('id')
              .eq('storage_path', path)
              .limit(1);
          if (references.isNotEmpty) {
            _uncommittedCleanup.remove(path);
            continue;
          }
        }
        await db.storage.from(_bucket).remove([path]);
        // Delete only after Storage.remove succeeded. Failure leaves the queue.
        await db.from('storage_cleanup_queue').delete().eq('path', path);
        _uncommittedCleanup.remove(path);
        removed++;
      } catch (_) {
        unavailable = true;
        _uncommittedCleanup.add(path);
      }
    }
    await _persistLocalCleanup();
    var pending = unavailable || _uncommittedCleanup.isNotEmpty;
    try {
      final remaining = await db
          .from('storage_cleanup_queue')
          .select('id')
          .limit(1);
      pending = pending || remaining.isNotEmpty;
    } catch (_) {
      pending = true;
    }
    return AdminCleanupResult(removed: removed, pending: pending);
  }
}
