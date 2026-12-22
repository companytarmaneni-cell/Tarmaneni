import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/cart_item.dart';
import '../models/product.dart';

class CartController extends ChangeNotifier {
  /// The server also bounds line quantities; stock may impose a lower limit.
  static const maxLineQuantity = 1000;
  static const _keyPrefix = 'cart.v1.';

  final SharedPreferences _preferences;
  final List<CartItem> _items = [];
  String? _userId;
  bool _loading = false;
  bool _disposed = false;
  int _loadGeneration = 0;
  Future<void> _writes = Future<void>.value();

  CartController(this._preferences);

  List<CartItem> get items => List.unmodifiable(_items);
  int get count => _items.fold(0, (total, item) => total + item.quantity);
  String? get userId => _userId;

  Future<void> loadForUser(String? uid) async {
    final nextUser = uid == null || uid.trim().isEmpty ? null : uid.trim();
    if (nextUser == _userId && !_loading) {
      await _writes;
      return;
    }
    final generation = ++_loadGeneration;
    _userId = nextUser;
    _loading = true;
    _items.clear();
    _notify();
    // Wait for captured writes before reading the same account's preferences.
    // Old writes keep their old account key and can never overwrite a new one.
    await _writes;
    if (_disposed || generation != _loadGeneration) return;
    if (nextUser != null) {
      final saved = _preferences.get('$_keyPrefix$nextUser');
      if (saved is String) _restore(saved);
    }
    _loading = false;
    _notify();
  }

  Future<void> waitUntilReadyForUser(
    String uid, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final elapsed = Stopwatch()..start();
    while (true) {
      if (_disposed) throw StateError('cart_unavailable');
      if (_userId == uid && !_loading) {
        await _writes;
        return;
      }
      if (elapsed.elapsed >= timeout) throw StateError('cart_loading');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> add(
    Product product, {
    ProductVariant? variant,
    int quantity = 1,
  }) {
    _requireReady();
    _validateQuantity(quantity);
    if (!product.isActive) throw StateError('product_unavailable');
    // Copy the snapshot to keep caller-owned lists from changing cart state.
    final snapshot = Product.fromMap(product.toMap());
    final selected = _selectedVariant(snapshot, variant);
    final candidate = CartItem(
      product: snapshot,
      variant: selected,
      quantity: quantity,
    );
    final existingIndex = _items.indexWhere(
      (item) => item.key == candidate.key,
    );
    final total =
        quantity + (existingIndex < 0 ? 0 : _items[existingIndex].quantity);
    _validateQuantity(total);
    if (candidate.stock < total) throw StateError('insufficient_stock');
    // Refresh all lines for this product from the latest supplied snapshot.
    // Removed/inactive options are dropped; reduced stocks are safely clamped.
    final refreshed = <CartItem>[];
    for (final item in _items) {
      if (item.product.id != snapshot.id) {
        refreshed.add(item);
        continue;
      }
      if (item.key == candidate.key) continue;
      try {
        final option = _selectedVariant(snapshot, item.variant);
        final available = option?.stock ?? snapshot.stock;
        if (available < 1) continue;
        refreshed.add(
          CartItem(
            product: snapshot,
            variant: option,
            quantity: item.quantity.clamp(
              1,
              available.clamp(1, maxLineQuantity),
            ),
          ),
        );
      } on StateError {
        // A former direct line or archived/removed variant is no longer valid.
      }
    }
    final updated = CartItem(
      product: snapshot,
      variant: selected,
      quantity: total,
    );
    final insertionIndex = existingIndex < 0
        ? refreshed.length
        : existingIndex.clamp(0, refreshed.length);
    refreshed.insert(insertionIndex, updated);
    _items
      ..clear()
      ..addAll(refreshed);
    final write = _persist();
    _notify();
    return write;
  }

  Future<void> setQuantity(String key, int quantity) {
    _requireReady();
    if (quantity == 0) return remove(key);
    _validateQuantity(quantity);
    final index = _items.indexWhere((item) => item.key == key);
    if (index < 0) throw StateError('cart_item_not_found');
    final item = _items[index];
    if (!item.product.isActive) throw StateError('product_unavailable');
    final selected = _selectedVariant(item.product, item.variant);
    final available = selected?.stock ?? item.product.stock;
    if (quantity > available) throw StateError('insufficient_stock');
    _items[index] = CartItem(
      product: item.product,
      variant: selected,
      quantity: quantity,
    );
    final write = _persist();
    _notify();
    return write;
  }

  Future<void> remove(String key) {
    _requireReady();
    _items.removeWhere((item) => item.key == key);
    final write = _persist();
    _notify();
    return write;
  }

  Future<void> clear() {
    // Logout uses loadForUser(null), not clear: another account's cart is kept.
    if (_userId == null) return Future<void>.value();
    _requireReady();
    _items.clear();
    final write = _persist();
    _notify();
    return write;
  }

  double subtotal() {
    var total = 0.0;
    for (final item in _items) {
      total += item.product.effectivePrice * item.quantity;
    }
    if (!total.isFinite) throw StateError('invalid_amount');
    return total;
  }

  ProductVariant? _selectedVariant(Product product, ProductVariant? variant) {
    if (variant == null) {
      if (product.variants.isNotEmpty) throw StateError('variant_required');
      return null;
    }
    if (variant.productId != product.id) {
      throw StateError('variant_product_mismatch');
    }
    if (!variant.isActive) throw StateError('variant_unavailable');
    ProductVariant? found;
    for (final option in product.variants) {
      if (option.id == variant.id && option.productId == product.id) {
        found = option;
        break;
      }
    }
    if (found == null || !found.isActive) {
      throw StateError('variant_unavailable');
    }
    if (found.stock < 1) throw StateError('insufficient_stock');
    return found;
  }

  void _validateQuantity(int quantity) {
    if (quantity < 1 || quantity > maxLineQuantity) {
      throw ArgumentError('invalid_quantity');
    }
  }

  void _requireReady() {
    if (_disposed) throw StateError('cart_unavailable');
    if (_userId == null) throw StateError('authentication_required');
    if (_loading) throw StateError('cart_loading');
  }

  void _restore(String saved) {
    try {
      final decoded = jsonDecode(saved);
      final Object? rawItems = decoded is Map ? decoded['items'] : decoded;
      if (rawItems is! List) return;
      final byKey = <String, CartItem>{};
      for (final raw in rawItems) {
        try {
          if (raw is! Map) continue;
          final item = CartItem.fromMap(Map<String, dynamic>.from(raw));
          if (item.quantity > maxLineQuantity) continue;
          // Restore snapshots, not claims about live inventory. The order RPC
          // revalidates current prices, variant ownership, activity and stock.
          if (item.variant != null &&
              !item.product.variants.any(
                (variant) =>
                    variant.id == item.variant!.id &&
                    variant.productId == item.product.id,
              )) {
            continue;
          }
          if (item.variant == null && item.product.variants.isNotEmpty) {
            continue;
          }
          byKey[item.key] = item;
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
      _items.addAll(byKey.values);
    } on FormatException {
      // A corrupt local preference is not a valid order and is never submitted.
    } on TypeError {
      // Ignore malformed persisted types without exposing implementation data.
    }
  }

  Future<void> _persist() {
    final uid = _userId!;
    final payload = jsonEncode({
      'version': 1,
      'items': _items.map((item) => item.toMap()).toList(),
    });
    final write = _writes.then((_) async {
      if (!await _preferences.setString('$_keyPrefix$uid', payload)) {
        throw StateError('persistence_failed');
      }
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGeneration++;
    super.dispose();
  }
}
