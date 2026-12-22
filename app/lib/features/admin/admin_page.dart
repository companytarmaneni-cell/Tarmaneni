import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/services/admin_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/settings/app_settings.dart';
import '../../core/widgets/store_widgets.dart';
import '../auth/language_action.dart';
import '../orders/orders_page.dart';
import 'about_store_admin_page.dart';
import 'market_insights_page.dart';
import 'product_editor_page.dart';
import 'sales_reports_page.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  late final AdminService _service;
  List<Map<String, dynamic>> _products = [];
  bool _checking = true;
  bool _authorized = false;
  bool _loading = false;
  bool _busy = false;
  bool _hasMore = false;
  bool _cleanupPending = false;
  bool _demoDataReady = true;
  int _demoDataCount = 0;
  int _page = 0;
  int _revision = 0;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _service = AdminService(Supabase.instance.client);
    _checkAccess();
  }

  Future<void> _checkAccess() async {
    final revision = ++_revision;
    setState(() {
      _checking = true;
      _authorized = false;
      _products = [];
      _error = null;
    });
    try {
      final allowed = await _service.isAdmin();
      if (!mounted || revision != _revision) return;
      setState(() {
        _authorized = allowed;
        _checking = false;
      });
      if (allowed) await _loadPage(0);
    } catch (error) {
      if (!mounted || revision != _revision) return;
      setState(() {
        _checking = false;
        _error = error;
      });
    }
  }

  Future<void> _loadPage(int page) async {
    if (!_authorized) return;
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _service.products(page: page);
      int? demoDataCount;
      try {
        demoDataCount = await _service.demoDataCount();
      } catch (_) {
        // Older databases remain usable; demo management requires its migration.
      }
      if (!mounted || revision != _revision) return;
      setState(() {
        _products = result.products;
        _page = page;
        _hasMore = result.hasMore;
        _demoDataReady = demoDataCount != null;
        _demoDataCount = demoDataCount ?? 0;
      });
    } catch (error) {
      if (mounted && revision == _revision) setState(() => _error = error);
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  void _notify(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _edit([String? productId]) async {
    if (_busy || _loading) return;
    setState(() => _busy = true);
    try {
      final product = productId == null
          ? null
          : await _service.product(productId);
      if (!mounted) return;
      final result = await Navigator.of(context).push<AdminCleanupResult>(
        MaterialPageRoute(
          builder: (_) =>
              ProductEditorPage(service: _service, product: product),
        ),
      );
      if (!mounted) return;
      if (result != null) {
        setState(() => _cleanupPending = result.pending);
        final settings = context.read<AppSettings>();
        _notify(settings.tr('تم حفظ المنتج', 'Product saved'));
        await _loadPage(_page);
      }
    } catch (error) {
      if (!mounted) return;
      _notify(friendlyError(error, context.read<AppSettings>().isArabic));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleArchive(Map<String, dynamic> product) async {
    if (_busy || _loading) return;
    final active = product['is_active'] == true;
    final settings = context.read<AppSettings>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final s = dialogContext.watch<AppSettings>();
        return AlertDialog(
          title: Text(
            active
                ? s.tr('أرشفة المنتج؟', 'Archive product?')
                : s.tr('تفعيل المنتج؟', 'Activate product?'),
          ),
          content: Text(
            active
                ? s.tr(
                    'سيُخفى المنتج من المتجر مع الاحتفاظ بالطلبات والصور.',
                    'The product will be hidden from the store. Orders and images are retained.',
                  )
                : s.tr(
                    'سيصبح المنتج متاحاً في المتجر إذا كان قسمه نشطاً.',
                    'The product will become available in the store if its category is active.',
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(s.tr('إلغاء', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(s.tr('تأكيد', 'Confirm')),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      final result = await _service.setProductActive(
        product['id'] as String,
        !active,
      );
      if (!mounted) return;
      setState(() => _cleanupPending = result.cleanup.pending);
      _notify(
        active
            ? settings.tr('تمت أرشفة المنتج', 'Product archived')
            : settings.tr('تم تفعيل المنتج', 'Product activated'),
      );
      await _loadPage(_page);
    } catch (error) {
      if (mounted) {
        _notify(friendlyError(error, context.read<AppSettings>().isArabic));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> product) async {
    if (_busy || _loading) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final settings = dialogContext.watch<AppSettings>();
        return AlertDialog(
          title: Text(
            settings.tr('حذف المنتج نهائياً؟', 'Permanently delete product?'),
          ),
          content: Text(
            settings.tr(
              'لا يمكن التراجع عن هذا الإجراء. سيُرفض الحذف إذا وُجدت طلبات غير مكتملة. يمكنك أرشفة المنتج بدلاً من ذلك.',
              'This cannot be undone. Deletion is rejected while orders are unsettled. You can archive the product instead.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(settings.tr('إلغاء', 'Cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(settings.tr('حذف نهائي', 'Delete permanently')),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      final cleanup = await _service.deleteProduct(product['id'] as String);
      if (!mounted) return;
      setState(() => _cleanupPending = cleanup.pending);
      _notify(
        context.read<AppSettings>().tr('تم حذف المنتج', 'Product deleted'),
      );
      await _loadPage(_products.length == 1 && _page > 0 ? _page - 1 : _page);
    } catch (error) {
      if (mounted) {
        _notify(friendlyError(error, context.read<AppSettings>().isArabic));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _retryCleanup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await _service.retryCleanup();
      if (!mounted) return;
      setState(() => _cleanupPending = result.pending);
      final settings = context.read<AppSettings>();
      _notify(
        result.pending
            ? settings.tr(
                'بعض الصور ما زالت تنتظر التنظيف. أعد المحاولة لاحقاً.',
                'Some images still await cleanup. Retry later.',
              )
            : settings.tr(
                'اكتمل تنظيف الصور غير المستخدمة',
                'Unused image cleanup completed',
              ),
      );
    } catch (error) {
      if (mounted) {
        _notify(friendlyError(error, context.read<AppSettings>().isArabic));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    ++_revision;
    super.dispose();
  }

  Future<void> _manageDemoData() async {
    if (_busy || _loading) return;
    final settings = context.read<AppSettings>();
    final deleting = _demoDataCount > 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          deleting
              ? settings.tr('حذف بيانات الديمو؟', 'Delete demo data?')
              : settings.tr('إضافة بيانات تجريبية؟', 'Add demo data?'),
        ),
        content: Text(
          deleting
              ? settings.tr(
                  'سيُحذف كتالوج الديمو فقط. قد يتعذر الحذف إذا ارتبطت منتجاته بطلبات غير مكتملة.',
                  'Only demo catalog items will be deleted. Deletion may be blocked while unsettled orders reference them.',
                )
              : settings.tr(
                  'ستُضاف ستة منتجات موسومة بوضوح كعينات، ولن يمكن طلبها من المتجر.',
                  'Six clearly labeled sample products will be added. They cannot be ordered from the store.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(settings.tr('إلغاء', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              deleting
                  ? settings.tr('حذف الديمو', 'Delete demo')
                  : settings.tr('إضافة الديمو', 'Add demo'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      final changed = deleting
          ? await _service.deleteDemoData()
          : await _service.seedDemoData();
      if (!mounted) return;
      _notify(
        deleting
            ? settings.tr('تم حذف بيانات الديمو', 'Demo data deleted')
            : settings.tr(
                'تمت إضافة $changed منتجات تجريبية',
                '$changed demo products added',
              ),
      );
      await _loadPage(_page);
    } catch (error) {
      if (mounted) {
        _notify(friendlyError(error, context.read<AppSettings>().isArabic));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final locked = _busy || _loading;
    return Scaffold(
      appBar: AppBar(
        title: Text(settings.tr('إدارة LVC', 'LVC administration')),
        actions: [
          if (_authorized)
            IconButton(
              tooltip: settings.tr('تحليلات السوق', 'Market insights'),
              onPressed: locked
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const MarketInsightsPage(),
                      ),
                    ),
              icon: const Icon(Icons.query_stats),
            ),
          if (_authorized)
            IconButton(
              tooltip: settings.tr('إدارة الطلبات', 'Manage orders'),
              onPressed: locked
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const OrdersPage()),
                    ),
              icon: const Icon(Icons.receipt_long),
            ),
          LanguageAction(enabled: !_busy),
        ],
      ),
      floatingActionButton: _authorized
          ? FloatingActionButton.extended(
              onPressed: locked ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: Text(settings.tr('إضافة منتج', 'Add product')),
            )
          : null,
      body: _checking
          ? const Center(child: CircularProgressIndicator())
          : !_authorized
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.admin_panel_settings_outlined, size: 48),
                    const SizedBox(height: 16),
                    Text(
                      _error == null
                          ? settings.tr(
                              'هذه الصفحة مخصصة للمشرفين فقط.',
                              'This page is for administrators only.',
                            )
                          : friendlyError(_error!, settings.isArabic),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: _checkAccess,
                      child: Text(settings.tr('إعادة التحقق', 'Check again')),
                    ),
                    TextButton(
                      onPressed: () => Navigator.maybeOf(context)?.maybePop(),
                      child: Text(settings.tr('العودة', 'Go back')),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: locked ? () async {} : () => _loadPage(_page),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                children: [
                  Text(
                    settings.tr('المنتجات والمخزون', 'Products & inventory'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    settings.tr(
                      'تُسجّل أسعار البيع والتخفيض ورأس المال بالليرة السورية الجديدة. رأس المال خاص بالمدير، والمتغيرات النشطة لها مخزون مستقل.',
                      'Selling prices, discounts and cost are entered directly in new Syrian pounds. Cost is private to admins; active variants have their own inventory.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                backgroundColor: Color(0xFFF3ECFA),
                                foregroundColor: Color(0xFF65408A),
                                child: Icon(Icons.science_outlined),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      settings.tr(
                                        'بيانات المتجر التجريبية',
                                        'Store demo data',
                                      ),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    Text(
                                      settings.tr(
                                        'منتجات موسومة كديمو وغير قابلة للطلب. الموجود حالياً: $_demoDataCount',
                                        'Clearly marked demo products that cannot be ordered. Current count: $_demoDataCount',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: locked || !_demoDataReady
                                ? null
                                : _manageDemoData,
                            icon: Icon(
                              _demoDataCount > 0
                                  ? Icons.delete_outline
                                  : Icons.add_circle_outline,
                            ),
                            label: Text(
                              !_demoDataReady
                                  ? settings.tr(
                                      'طبّق ترحيل قاعدة البيانات لتفعيل الديمو',
                                      'Apply the database migration to enable demo data',
                                    )
                                  : _demoDataCount > 0
                                  ? settings.tr(
                                      'حذف بيانات الديمو',
                                      'Delete demo data',
                                    )
                                  : settings.tr(
                                      'إضافة بيانات تجريبية',
                                      'Add demo data',
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFF4EFE6),
                        foregroundColor: Color(0xFF806032),
                        child: Icon(Icons.insights_outlined),
                      ),
                      title: Text(
                        settings.tr(
                          'نشاط الجمهور وطلب السوق',
                          'Audience activity and market demand',
                        ),
                      ),
                      subtitle: Text(
                        settings.tr(
                          'المشاهدات والإعجابات وإضافات السلة والطلبات وأعلى المنتجات.',
                          'Views, likes, cart additions, purchase requests and top products.',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: locked
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const MarketInsightsPage(),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFF4EFE6),
                        foregroundColor: Color(0xFF806032),
                        child: Icon(Icons.summarize_outlined),
                      ),
                      title: Text(
                        settings.tr(
                          'تقارير المبيعات وExcel',
                          'Sales reports & Excel',
                        ),
                      ),
                      subtitle: Text(
                        settings.tr(
                          'إحصائية أسبوعية وشهرية للقطع المباعة حسب الاسم واللون والقياس، مع تصدير Excel.',
                          'Weekly and monthly sold units by name, color and size, with Excel export.',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: locked
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const SalesReportsPage(),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFF4EFE6),
                        foregroundColor: Color(0xFF806032),
                        child: Icon(Icons.storefront_outlined),
                      ),
                      title: Text(
                        settings.tr('إدارة صفحة من نحن', 'Manage About us'),
                      ),
                      subtitle: Text(
                        settings.tr(
                          'تعديل بيانات المتجر والفروع والروابط والأقسام المنشورة.',
                          'Edit store details, branches, social links and published sections.',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: locked
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const AboutStoreAdminPage(),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: locked ? null : _retryCleanup,
                    icon: const Icon(Icons.cleaning_services_outlined),
                    label: Text(
                      settings.tr(
                        'إعادة تنظيف الصور غير المستخدمة',
                        'Retry unused image cleanup',
                      ),
                    ),
                  ),
                  if (_cleanupPending)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        settings.tr(
                          'الحفظ مكتمل، لكن بعض الملفات تنتظر التنظيف. يمكنك إعادة المحاولة بأمان.',
                          'Database changes are saved, but some files await cleanup. You can safely retry.',
                        ),
                      ),
                    ),
                  if (_loading || _busy) const LinearProgressIndicator(),
                  if (_error != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            Text(friendlyError(_error!, settings.isArabic)),
                            TextButton(
                              onPressed: locked ? null : () => _loadPage(_page),
                              child: Text(
                                settings.tr('إعادة المحاولة', 'Retry'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (!_loading && _error == null && _products.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        settings.tr(
                          'لا توجد منتجات في هذه الصفحة.',
                          'No products on this page.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ..._products.map(
                    (product) => _productCard(product, settings, locked),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      OutlinedButton(
                        onPressed: locked || _page == 0
                            ? null
                            : () => _loadPage(_page - 1),
                        child: Text(settings.tr('السابق', 'Previous')),
                      ),
                      Text(
                        settings.tr('صفحة ${_page + 1}', 'Page ${_page + 1}'),
                      ),
                      OutlinedButton(
                        onPressed: locked || !_hasMore
                            ? null
                            : () => _loadPage(_page + 1),
                        child: Text(settings.tr('التالي', 'Next')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }

  Widget _productCard(
    Map<String, dynamic> product,
    AppSettings settings,
    bool locked,
  ) {
    final paths = AdminService.imagePaths(product);
    final active = product['is_active'] == true;
    final name =
        (settings.isArabic ? product['name_ar'] : product['name_en'])
            as String? ??
        '';
    final rawPrice = product['sale_price'] ?? product['price'];
    final sellingPrice = rawPrice is num
        ? rawPrice.toDouble()
        : double.tryParse('$rawPrice') ?? 0;
    final costPrice = AdminService.costPrice(product);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: paths.isEmpty
                      ? const SizedBox(
                          width: 64,
                          height: 78,
                          child: Icon(Icons.image_outlined),
                        )
                      : Image.network(
                          _service.imageUrl(paths.first),
                          width: 64,
                          height: 78,
                          fit: BoxFit.cover,
                          errorBuilder: (_, error, stack) => const SizedBox(
                            width: 64,
                            height: 78,
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (product['is_demo'] == true)
                        Text(
                          settings.tr('منتج ديمو', 'DEMO PRODUCT'),
                          style: const TextStyle(
                            color: Color(0xFF65408A),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      Text(
                        settings.tr(
                          'سعر المبيع: ${formatSypMoney(sellingPrice, true)}',
                          'Selling price: ${formatSypMoney(sellingPrice, false)}',
                        ),
                      ),
                      Text(
                        settings.tr(
                          costPrice == null
                              ? 'رأس المال: غير محدد — خاص بالمدير'
                              : 'رأس المال: ${formatSypMoney(costPrice, true)} — خاص بالمدير',
                          costPrice == null
                              ? 'Cost: not set — admin only'
                              : 'Cost: ${formatSypMoney(costPrice, false)} — admin only',
                        ),
                      ),
                      Text(
                        settings.tr(
                          'المخزون: ${product['stock_quantity'] ?? 0}',
                          'Stock: ${product['stock_quantity'] ?? 0}',
                        ),
                      ),
                      Text(
                        active
                            ? settings.tr('نشط', 'Active')
                            : settings.tr('مؤرشف', 'Archived'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: locked
                      ? null
                      : () => _edit(product['id'] as String),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(settings.tr('تعديل', 'Edit')),
                ),
                TextButton.icon(
                  onPressed: locked ? null : () => _toggleArchive(product),
                  icon: Icon(
                    active ? Icons.archive_outlined : Icons.unarchive_outlined,
                  ),
                  label: Text(
                    active
                        ? settings.tr('أرشفة', 'Archive')
                        : settings.tr('تفعيل', 'Activate'),
                  ),
                ),
                TextButton.icon(
                  onPressed: locked ? null : () => _delete(product),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(settings.tr('حذف', 'Delete')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
