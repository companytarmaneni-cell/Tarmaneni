import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/order_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/widgets/store_widgets.dart';

String orderStatus(String value, AppSettings s) => switch (value) {
  'pending' => s.tr('معلّق', 'Pending'),
  'confirmed' => s.tr('مؤكد', 'Confirmed'),
  'processing' => s.tr('قيد التجهيز', 'Processing'),
  'shipped' => s.tr('تم الشحن', 'Shipped'),
  'delivered' => s.tr('تم التسليم', 'Delivered'),
  'cancelled' => s.tr('ملغى', 'Cancelled'),
  _ => value,
};

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  final service = OrderService(Supabase.instance.client);
  List<Map<String, dynamic>> orders = [];
  bool loading = true, admin = false;
  String? error;
  final Set<String> busy = {};
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final db = Supabase.instance.client;
      final uid = db.auth.currentUser?.id;
      final profile = uid == null
          ? null
          : await db
                .from('profiles')
                .select('role')
                .eq('id', uid)
                .maybeSingle();
      final rows = await service.orders();
      if (mounted) {
        setState(() {
          orders = rows;
          admin = profile?['role'] == 'admin';
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = friendlyError(e, context.read<AppSettings>().isArabic);
        });
      }
    }
  }

  List<String> nextStatuses(String status) => switch (status) {
    'pending' => ['confirmed', 'cancelled'],
    'confirmed' => ['processing', 'cancelled'],
    'processing' => ['shipped', 'cancelled'],
    'shipped' => ['delivered'],
    _ => [],
  };
  Future<void> update(Map<String, dynamic> order, String status) async {
    final s = context.read<AppSettings>();
    final id = order['id'] as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.tr('تغيير حالة الطلب؟', 'Change order status?')),
        content: Text(
          '${s.tr('الحالة الجديدة', 'New status')}: ${orderStatus(status, s)}${status == 'cancelled' ? s.tr('\nيُعاد المخزون المحجوز مرة واحدة.', '\nReserved stock is restored once.') : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.tr('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.tr('تأكيد', 'Confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || busy.contains(id)) return;
    setState(() => busy.add(id));
    try {
      if (admin) {
        await service.transition(id, status);
      } else {
        await service.cancel(id);
      }
      if (mounted) await load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(friendlyError(e, s.isArabic))));
      }
    } finally {
      if (mounted) setState(() => busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          admin
              ? s.tr('إدارة الطلبات', 'Manage orders')
              : s.tr('طلباتي', 'My orders'),
        ),
        actions: [
          IconButton(
            tooltip: s.tr('تحديث', 'Refresh'),
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: RetryMessage(message: error!, onRetry: load),
            )
          : RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                itemCount: orders.isEmpty ? 1 : orders.length,
                itemBuilder: (context, index) {
                  if (orders.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        s.tr('لا توجد طلبات بعد.', 'No orders yet.'),
                        textAlign: TextAlign.center,
                      ),
                    );
                  }
                  final order = orders[index];
                  final id = order['id'] as String;
                  final status = order['status'] as String;
                  final historicalCurrency =
                      order['currency'] != AppSettings.publicCurrency;
                  final items = List<Map<String, dynamic>>.from(
                    order['order_items'] as List? ?? [],
                  );
                  final created = DateTime.tryParse('${order['created_at']}');
                  final deliveryFee = order['delivery_fee'] is num
                      ? (order['delivery_fee'] as num).toDouble()
                      : double.tryParse('${order['delivery_fee']}') ?? 0;
                  final date = created == null
                      ? ''
                      : DateFormat.yMMMd(
                          s.isArabic ? 'ar' : 'en',
                        ).add_jm().format(created.toLocal());
                  return Card(
                    child: ExpansionTile(
                      title: Text(
                        '${s.tr('طلب', 'Order')} ${id.substring(0, 8).toUpperCase()}',
                      ),
                      subtitle: Text(
                        '${orderStatus(status, s)} — ${formatStoredOrderMoney(order['total'], order['currency'], s.isArabic)}\n$date',
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SelectableText(
                            '${s.tr('المعرف الكامل', 'Full ID')}: $id',
                          ),
                        ),
                        const Divider(),
                        ...items.map(
                          (item) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${item[s.isArabic ? 'product_name_ar' : 'product_name_en']} × ${item['quantity']}',
                            ),
                            subtitle: Text(
                              [item['selected_size'], item['selected_color']]
                                  .where((v) => v != null && '$v'.isNotEmpty)
                                  .join(' / '),
                            ),
                            trailing: historicalCurrency
                                ? null
                                : Text(
                                    formatStoredOrderMoney(
                                      item['unit_price'],
                                      order['currency'],
                                      s.isArabic,
                                    ),
                                  ),
                          ),
                        ),
                        const Divider(),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            '${s.tr('العميل', 'Customer')}: ${order['customer_name']}\n${s.tr('الهاتف', 'Phone')}: ${order['phone']}\n${s.tr('العنوان', 'Address')}: ${order['address']}',
                          ),
                        ),
                        if ((order['notes'] as String? ?? '').isNotEmpty)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              '${s.tr('ملاحظات', 'Notes')}: ${order['notes']}',
                            ),
                          ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            historicalCurrency
                                ? s.tr('الدفع عند الاستلام', 'Cash on delivery')
                                : '${s.tr('مجموع المنتجات', 'Items subtotal')}: ${formatStoredOrderMoney(order['subtotal'], order['currency'], s.isArabic)}\n${deliveryFee == 0 ? s.tr('أجرة التوصيل يتم الاتفاق عليها هاتفياً ولا تدخل في المجموع', 'Delivery charge is agreed by phone and is not included in the total') : '${s.tr('التوصيل', 'Delivery')}: ${formatStoredOrderMoney(order['delivery_fee'], order['currency'], s.isArabic)}'}\n${s.tr('الدفع عند الاستلام', 'Cash on delivery')}',
                          ),
                        ),
                        if (busy.contains(id))
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: LinearProgressIndicator(),
                          ),
                        if (admin && nextStatuses(status).isNotEmpty)
                          Wrap(
                            spacing: 8,
                            children: nextStatuses(status)
                                .map(
                                  (next) => OutlinedButton(
                                    onPressed: busy.contains(id)
                                        ? null
                                        : () => update(order, next),
                                    child: Text(orderStatus(next, s)),
                                  ),
                                )
                                .toList(),
                          ),
                        if (!admin && status == 'pending')
                          TextButton.icon(
                            onPressed: busy.contains(id)
                                ? null
                                : () => update(order, 'cancelled'),
                            icon: const Icon(Icons.cancel_outlined),
                            label: Text(s.tr('إلغاء الطلب', 'Cancel order')),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}
