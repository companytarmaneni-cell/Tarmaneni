import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/services/order_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/state/cart_controller.dart';
import '../../core/widgets/store_widgets.dart';
import '../orders/orders_page.dart';

double? computeSypCheckoutTotal(double itemsSubtotal) {
  if (!itemsSubtotal.isFinite || itemsSubtotal < 0) {
    return null;
  }
  return itemsSubtotal;
}

class CartPage extends StatefulWidget {
  const CartPage({super.key});
  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  void updateQuantity(String key, int value) {
    try {
      context.read<CartController>().setQuantity(key, value);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyError(e, context.read<AppSettings>().isArabic)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    final cart = context.watch<CartController>();
    final subtotal = cart.subtotal();
    return Scaffold(
      appBar: AppBar(title: Text(s.tr('سلة التسوق', 'Shopping cart'))),
      body: cart.items.isEmpty
          ? Center(
              child: Text(
                s.tr(
                  'السلة فارغة. أضف منتجات من المتجر.',
                  'Your cart is empty. Add products from the store.',
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ...cart.items.map(
                  (item) => Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 80,
                                height: 100,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: ProductImage(
                                    path: item.product.imagePaths.firstOrNull,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.product.name(s.isArabic),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    if (item.variant != null)
                                      Text(item.variant!.label(s.isArabic)),
                                    const SizedBox(height: 8),
                                    Text(
                                      displayMoney(
                                        item.product.effectivePrice,
                                        s.isArabic,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: s.tr('إزالة', 'Remove'),
                                onPressed: () => cart.remove(item.key),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              IconButton(
                                tooltip: s.tr(
                                  'تقليل الكمية',
                                  'Decrease quantity',
                                ),
                                onPressed: () =>
                                    updateQuantity(item.key, item.quantity - 1),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text('${item.quantity}'),
                              IconButton(
                                tooltip: s.tr(
                                  'زيادة الكمية',
                                  'Increase quantity',
                                ),
                                onPressed: item.quantity < item.stock
                                    ? () => updateQuantity(
                                        item.key,
                                        item.quantity + 1,
                                      )
                                    : null,
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '${s.tr('مجموع المنتجات التقديري (لا يشمل التوصيل)', 'Estimated items subtotal (delivery not included)')}: ${displayMoney(subtotal, s.isArabic)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  s.tr(
                    'سيتم الاتفاق على أجرة التوصيل مباشرةً معك هاتفياً؛ لا تدخل في مجموع المنتجات. السلة لا تحجز المخزون.',
                    'The delivery charge is agreed with you directly by phone and is not included in the items subtotal. A cart does not reserve stock.',
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const CheckoutPage(),
                    ),
                  ),
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: Text(s.tr('متابعة الطلب', 'Continue to checkout')),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }
}

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key});
  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  final form = GlobalKey<FormState>();
  final name = TextEditingController(),
      phone = TextEditingController(),
      address = TextEditingController(),
      notes = TextEditingController();
  bool busy = false, loading = true, accepting = true;
  bool setupReady = false;
  String? error;
  String? pendingId;
  String? pendingFingerprint;
  String get pendingKey =>
      'checkout_attempt_${Supabase.instance.client.auth.currentUser?.id}';
  @override
  void initState() {
    super.initState();
    loadSettings();
  }

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    address.dispose();
    notes.dispose();
    super.dispose();
  }

  double? currentEstimate(CartController cart) {
    return computeSypCheckoutTotal(cart.subtotal());
  }

  Future<void> loadSettings() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(pendingKey);
      if (saved != null) {
        final attempt = jsonDecode(saved) as Map<String, dynamic>;
        pendingId = attempt['id'] as String?;
      }
      final row = await Supabase.instance.client
          .from('store_settings')
          .select('accepting_orders')
          .eq('id', true)
          .single();
      if (!mounted) return;
      setState(() {
        accepting = row['accepting_orders'] as bool;
        loading = false;
        setupReady = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          error = friendlyError(e, context.read<AppSettings>().isArabic);
        });
      }
    }
  }

  Future<void> abandonAttempt() async {
    final s = context.read<AppSettings>();
    final agreed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.tr('بدء محاولة جديدة؟', 'Start a new attempt?')),
        content: Text(
          s.tr(
            'تحقق من طلباتك أولًا؛ ربما نجحت المحاولة السابقة رغم انقطاع الاتصال. هذه الخطوة لا تلغي أي طلب قائم وقد تؤدي إلى طلب إضافي.',
            'Check your orders first: the previous attempt may have succeeded despite a connection error. This does not cancel an existing order and could create another order.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.tr('رجوع', 'Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.tr('تحققت، ابدأ من جديد', 'I checked, start again')),
          ),
        ],
      ),
    );
    if (agreed != true) return;
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(pendingKey);
    if (mounted) {
      setState(() {
        pendingId = null;
        pendingFingerprint = null;
        error = null;
      });
    }
  }

  Future<void> submit() async {
    final s = context.read<AppSettings>();
    final cart = context.read<CartController>();
    if (busy ||
        !setupReady ||
        !accepting ||
        !form.currentState!.validate() ||
        cart.items.isEmpty) {
      return;
    }
    if (currentEstimate(cart) == null) {
      setState(
        () => error = friendlyError(StateError('invalid_amount'), s.isArabic),
      );
      return;
    }
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null || cart.userId != uid) return;
    final items = List.of(cart.items);
    final fingerprint = jsonEncode({
      'items': items.map((i) => i.toRequest()).toList(),
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'address': address.text.trim(),
      'notes': notes.text.trim(),
      'currency': AppSettings.publicCurrency,
    });
    if (pendingFingerprint != null && pendingFingerprint != fingerprint) {
      setState(
        () => error = s.tr(
          'توجد محاولة سابقة ببيانات مختلفة. راجع طلباتك قبل بدء محاولة جديدة أو أعد إدخال البيانات الأصلية.',
          'A previous attempt has different details. Check your orders before starting again, or re-enter the original details.',
        ),
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final key = pendingKey;
    try {
      final preferences = await SharedPreferences.getInstance();
      pendingId ??= const Uuid().v4();
      pendingFingerprint = fingerprint;
      // Keep only the idempotency UUID locally. Contact and address details stay
      // in memory; the server compares the request payload for safe retries.
      await preferences.setString(key, jsonEncode({'id': pendingId}));
      final order = await OrderService(Supabase.instance.client).placeOrder(
        requestId: pendingId!,
        items: items,
        customerName: name.text.trim(),
        phone: phone.text.trim(),
        address: address.text.trim(),
        notes: notes.text.trim(),
      );
      await preferences.remove(key);
      if (!mounted || Supabase.instance.client.auth.currentUser?.id != uid) {
        return;
      }
      cart.clear();
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(s.tr('تم إنشاء الطلب', 'Order created')),
          content: Text(
            '${s.tr('رقم الطلب', 'Order ID')}: ${order['id']}\n${s.tr('مجموع المنتجات (لا يشمل التوصيل)', 'Items subtotal (delivery not included)')}: ${formatStoredOrderMoney(order['total'], order['currency'], s.isArabic)}\n${s.tr('سيتواصل المتجر معك هاتفياً للاتفاق على أجرة التوصيل.', 'The store will contact you by phone to agree on the delivery charge.')}\n${s.tr('الدفع عند الاستلام', 'Cash on delivery')}',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.tr('عرض الطلبات', 'View orders')),
            ),
          ],
        ),
      );
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute<void>(builder: (_) => const OrdersPage()),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = friendlyError(e, s.isArabic));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    final cart = context.watch<CartController>();
    final estimate = currentEstimate(cart);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text(s.tr('إتمام الطلب', 'Checkout'))),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : !setupReady
            ? RetryMessage(
                message:
                    error ??
                    s.tr(
                      'تعذر تحميل إعدادات المتجر.',
                      'Unable to load store settings.',
                    ),
                onRetry: loadSettings,
              )
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    s.tr('الدفع عند الاستلام', 'Cash on delivery'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    s.tr(
                      'لا يجري أي خصم إلكتروني. مجموع الطلب يشمل المنتجات فقط، وسيتواصل المتجر معك هاتفياً للاتفاق على أجرة التوصيل.',
                      'No online charge is made. The order subtotal includes products only; the store will contact you by phone to agree on the delivery charge.',
                    ),
                  ),
                  if (!accepting)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        s.tr(
                          'المتجر لا يستقبل طلبات حاليًا.',
                          'The store is not accepting orders right now.',
                        ),
                      ),
                    ),
                  const SizedBox(height: 20),
                  Form(
                    key: form,
                    child: Column(
                      children: [
                        TextFormField(
                          controller: name,
                          enabled: !busy,
                          maxLength: 120,
                          autofillHints: const [AutofillHints.name],
                          decoration: InputDecoration(
                            labelText: s.tr('الاسم الكامل', 'Full name'),
                          ),
                          validator: (v) => (v?.trim().length ?? 0) < 2
                              ? s.tr('أدخل اسمًا صحيحًا', 'Enter a valid name')
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: phone,
                          enabled: !busy,
                          maxLength: 30,
                          textDirection: TextDirection.ltr,
                          keyboardType: TextInputType.phone,
                          decoration: InputDecoration(
                            labelText: s.tr('رقم الهاتف', 'Phone number'),
                          ),
                          validator: (v) =>
                              !RegExp(
                                r'^\+?[0-9 ()-]{6,30}$',
                              ).hasMatch(v?.trim() ?? '')
                              ? s.tr(
                                  'أدخل رقم هاتف صحيحًا',
                                  'Enter a valid phone number',
                                )
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: address,
                          enabled: !busy,
                          maxLength: 500,
                          maxLines: 3,
                          decoration: InputDecoration(
                            labelText: s.tr(
                              'عنوان التوصيل بالتفصيل',
                              'Full delivery address',
                            ),
                          ),
                          validator: (v) => (v?.trim().length ?? 0) < 8
                              ? s.tr(
                                  'أدخل عنوانًا مفصلًا',
                                  'Enter a detailed address',
                                )
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: notes,
                          enabled: !busy,
                          maxLength: 1000,
                          maxLines: 2,
                          decoration: InputDecoration(
                            labelText: s.tr(
                              'ملاحظات اختيارية',
                              'Optional notes',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    s.tr(
                      'عملة الطلب: الليرة السورية (ل.س)',
                      'Order currency: Syrian pounds (SYP)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    estimate == null
                        ? unavailablePrice(s.isArabic)
                        : '${s.tr('مجموع المنتجات التقديري (لا يشمل التوصيل)', 'Estimated items subtotal (delivery not included)')}: ${displayMoney(estimate, s.isArabic)}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    s.tr(
                      'يعيد الخادم حساب مجموع المنتجات من الأسعار والمخزون الحاليين. أجرة التوصيل غير مشمولة ويُتفق عليها هاتفياً مع المتجر. يمكن إلغاء الطلب المعلّق من صفحة الطلبات.',
                      'The server recalculates the products subtotal from current prices and stock. Delivery is not included and is agreed with the store by phone. Pending orders can be cancelled from Orders.',
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (pendingId != null) ...[
                    Text(
                      s.tr(
                        'تُعاد المحاولة بنفس المعرف لمنع تكرار الطلب. عند الشك راجع طلباتك أولًا.',
                        'Retries use the same ID to prevent duplicate orders. Check Orders if the result is uncertain.',
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => const OrdersPage(),
                              ),
                            ),
                      child: Text(s.tr('التحقق من الطلبات', 'Check orders')),
                    ),
                    TextButton(
                      onPressed: busy ? null : abandonAttempt,
                      child: Text(
                        s.tr(
                          'بدء محاولة جديدة بعد التحقق',
                          'New attempt after checking',
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed:
                        busy ||
                            !accepting ||
                            estimate == null ||
                            cart.items.isEmpty
                        ? null
                        : submit,
                    child: Text(
                      busy
                          ? s.tr('جارٍ إنشاء الطلب...', 'Creating order...')
                          : s.tr(
                              'تأكيد طلب بالدفع عند الاستلام',
                              'Place cash-on-delivery order',
                            ),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
      ),
    );
  }
}
