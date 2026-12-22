import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/cart_item.dart';
import '../state/cart_controller.dart';

typedef OrderRpcCall =
    Future<dynamic> Function(String function, Map<String, dynamic> params);

class OrderService {
  final SupabaseClient db;
  final OrderRpcCall _rpc;
  final bool Function() _hasAuthenticatedUser;

  OrderService(
    this.db, {
    OrderRpcCall? rpc,
    bool Function()? hasAuthenticatedUser,
  }) : _rpc = rpc ?? ((function, params) => db.rpc(function, params: params)),
       _hasAuthenticatedUser =
           hasAuthenticatedUser ?? (() => db.auth.currentUser != null);

  Future<Map<String, dynamic>> placeOrder({
    required String requestId,
    required List<CartItem> items,
    required String customerName,
    required String phone,
    required String address,
    String notes = '',
  }) async {
    _requireUser();
    if (requestId.trim().isEmpty) throw ArgumentError('invalid_request_id');
    if (items.isEmpty || items.length > 100) {
      throw ArgumentError('invalid_items');
    }
    if (customerName.trim().isEmpty ||
        phone.trim().isEmpty ||
        address.trim().isEmpty) {
      throw ArgumentError('invalid_customer_details');
    }
    final keys = <String>{};
    for (final item in items) {
      if (!keys.add(item.key)) throw ArgumentError('duplicate_items');
      if (item.quantity < 1 || item.quantity > CartController.maxLineQuantity) {
        throw ArgumentError('invalid_quantity');
      }
      if (!item.product.isActive) throw StateError('product_unavailable');
      final variant = item.variant;
      if (variant == null) {
        if (item.product.variants.isNotEmpty) {
          throw StateError('variant_required');
        }
      } else {
        if (variant.productId != item.product.id) {
          throw StateError('variant_product_mismatch');
        }
        if (!variant.isActive ||
            !item.product.variants.any(
              (option) =>
                  option.id == variant.id &&
                  option.productId == item.product.id &&
                  option.isActive,
            )) {
          throw StateError('variant_unavailable');
        }
      }
      // Snapshot stock may be stale; only the server makes the final decision.
      // Never send client prices, totals, user IDs or stock writes.
    }
    final result = await _rpc('place_order', {
      'p_request_id': requestId.trim(),
      'p_items': items.map((item) => item.toRequest()).toList(),
      'p_customer_name': customerName.trim(),
      'p_phone': phone.trim(),
      'p_address': address.trim(),
      'p_notes': notes.trim(),
      'p_currency': 'SYP',
    });
    if (result is! Map) throw const FormatException('invalid_order_response');
    return Map<String, dynamic>.from(result);
  }

  Future<List<Map<String, dynamic>>> orders() async {
    _requireUser();
    // Owner/admin visibility is controlled by RLS; admin must see all orders.
    final data = await db
        .from('orders')
        .select('*,order_items(*)')
        .order('created_at', ascending: false)
        .order('id', ascending: false);
    return data.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<void> transition(String orderId, String status) async {
    _requireUser();
    if (!const {
      'confirmed',
      'processing',
      'shipped',
      'delivered',
      'cancelled',
    }.contains(status)) {
      throw ArgumentError('invalid_status');
    }
    await db.rpc(
      'admin_transition_order',
      params: {'p_order_id': orderId, 'p_status': status},
    );
  }

  Future<void> cancel(String orderId) async {
    _requireUser();
    await db.rpc('cancel_order', params: {'p_order_id': orderId});
  }

  void _requireUser() {
    if (!_hasAuthenticatedUser()) {
      throw StateError('authentication_required');
    }
  }
}
