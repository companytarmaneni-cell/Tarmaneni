import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_theme.dart';
import '../../core/services/error_messages.dart';
import '../../core/services/market_insights_service.dart';
import '../../core/settings/app_settings.dart';
import '../auth/language_action.dart';
import '../orders/orders_page.dart';

class MarketInsightsPage extends StatefulWidget {
  const MarketInsightsPage({super.key});

  @override
  State<MarketInsightsPage> createState() => _MarketInsightsPageState();
}

class _MarketInsightsPageState extends State<MarketInsightsPage> {
  late final MarketInsightsService _service;
  Timer? _refreshTimer;
  int _days = 30;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _topViewed = [];
  List<Map<String, dynamic>> _topDemand = [];
  List<Map<String, dynamic>> _activity = [];
  bool _loadedOnce = false;

  @override
  void initState() {
    super.initState();
    _service = MarketInsightsService(Supabase.instance.client);
    _load(reset: true);
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted || _loading || _loadingMore || _activity.length > 40) return;
      _load(reset: true, silent: true);
    });
  }

  Future<void> _load({required bool reset, bool silent = false}) async {
    if (_loadingMore || (!reset && !_hasMore)) return;
    final offset = reset ? 0 : _activity.length;
    setState(() {
      _error = null;
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final result = await _service.load(days: _days, activityOffset: offset);
      if (!mounted) return;
      final incoming = _mapList(result['activity']);
      final previousId = _activity.isEmpty
          ? null
          : _activity.first['event_id']?.toString();
      final incomingId = incoming.isEmpty
          ? null
          : incoming.first['event_id']?.toString();
      final notifyNewActivity =
          silent &&
          _loadedOnce &&
          incomingId != null &&
          incomingId != previousId;
      setState(() {
        _summary = _map(result['summary']);
        _topViewed = _mapList(result['top_viewed']);
        _topDemand = _mapList(result['top_demand']);
        _activity = reset ? incoming : [..._activity, ...incoming];
        _hasMore = result['has_more'] == true && incoming.isNotEmpty;
        _loadedOnce = true;
      });
      if (notifyNewActivity && mounted) {
        final settings = context.read<AppSettings>();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              settings.tr(
                'وصل نشاط جديد في المتجر. تم تحديث التحليلات.',
                'New store activity received. Insights have been refreshed.',
              ),
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = friendlyError(
            error,
            context.read<AppSettings>().isArabic,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  static Map<String, dynamic> _map(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static List<Map<String, dynamic>> _mapList(Object? value) => value is List
      ? value.whereType<Map>().map(Map<String, dynamic>.from).toList()
      : <Map<String, dynamic>>[];

  static int _number(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;

  String _productName(Map<String, dynamic> row, bool isArabic) {
    final value = isArabic ? row['name_ar'] : row['name_en'];
    return value is String && value.trim().isNotEmpty
        ? value
        : isArabic
        ? 'منتج محذوف'
        : 'Deleted product';
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final theme = Theme.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth = (width - 44) / 2;

    return Scaffold(
      appBar: AppBar(
        title: Text(settings.tr('تحليلات السوق', 'Market insights')),
        actions: [
          IconButton(
            tooltip: settings.tr('تحديث النشاط', 'Refresh activity'),
            onPressed: _loading || _loadingMore
                ? null
                : () => _load(reset: true),
            icon: const Icon(Icons.refresh),
          ),
          LanguageAction(),
        ],
      ),
      body: RefreshIndicator(
        color: AppTheme.gold,
        onRefresh: () => _load(reset: true),
        child: _loading && _summary.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 260),
                  Center(child: CircularProgressIndicator()),
                ],
              )
            : _error != null && _summary.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 100),
                  Icon(
                    Icons.cloud_off_outlined,
                    size: 44,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: 12),
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Center(
                    child: FilledButton.icon(
                      onPressed: _loading ? null : () => _load(reset: true),
                      icon: const Icon(Icons.refresh),
                      label: Text(settings.tr('إعادة المحاولة', 'Retry')),
                    ),
                  ),
                ],
              )
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  Text(
                    settings.tr(
                      'نبض المنتجات وطلبات الجمهور',
                      'Product engagement and customer demand',
                    ),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: AppTheme.navy,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    settings.tr(
                      'المؤشرات مجمعة للمنتجات ولا تعرض أسماء العملاء أو بيانات الاتصال.',
                      'Product-level totals only; customer names and contact details are not shown.',
                    ),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: _days,
                    decoration: InputDecoration(
                      labelText: settings.tr('الفترة', 'Period'),
                      prefixIcon: const Icon(Icons.date_range_outlined),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 7,
                        child: Text(settings.tr('آخر 7 أيام', 'Last 7 days')),
                      ),
                      DropdownMenuItem(
                        value: 30,
                        child: Text(
                          settings.tr('آخر 30 يوماً', 'Last 30 days'),
                        ),
                      ),
                      DropdownMenuItem(
                        value: 90,
                        child: Text(
                          settings.tr('آخر 90 يوماً', 'Last 90 days'),
                        ),
                      ),
                      DropdownMenuItem(
                        value: 365,
                        child: Text(settings.tr('آخر سنة', 'Last year')),
                      ),
                      DropdownMenuItem(
                        value: 0,
                        child: Text(settings.tr('كل الفترة', 'All time')),
                      ),
                    ],
                    onChanged: _loading || _loadingMore
                        ? null
                        : (value) {
                            if (value == null || value == _days) return;
                            setState(() => _days = value);
                            _load(reset: true);
                          },
                  ),
                  if (_loading) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(minHeight: 2),
                  ],
                  if (_error != null && _summary.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Card(
                      child: ListTile(
                        leading: Icon(
                          Icons.warning_amber_rounded,
                          color: theme.colorScheme.error,
                        ),
                        title: Text(_error!),
                        trailing: IconButton(
                          tooltip: settings.tr('إعادة المحاولة', 'Retry'),
                          onPressed: _loading ? null : () => _load(reset: true),
                          icon: const Icon(Icons.refresh),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _metricCard(
                        width: cardWidth,
                        title: settings.tr('مشاهدات', 'Views'),
                        value: _number(_summary['views']),
                        icon: Icons.visibility_outlined,
                        color: const Color(0xFF416A8A),
                      ),
                      _metricCard(
                        width: cardWidth,
                        title: settings.tr('إعجابات جديدة', 'New likes'),
                        value: _number(_summary['likes']),
                        icon: Icons.favorite_outline,
                        color: const Color(0xFFB04E5B),
                      ),
                      _metricCard(
                        width: cardWidth,
                        title: settings.tr('إضافات للسلة', 'Cart additions'),
                        value: _number(_summary['cart_adds']),
                        icon: Icons.shopping_cart_outlined,
                        color: AppTheme.gold,
                      ),
                      _metricCard(
                        width: cardWidth,
                        title: settings.tr('طلبات الشراء', 'Purchase requests'),
                        value: _number(_summary['orders']),
                        icon: Icons.receipt_long_outlined,
                        color: const Color(0xFF47775F),
                      ),
                      _metricCard(
                        width: cardWidth,
                        title: settings.tr('طلبات معلّقة', 'Pending orders'),
                        value: _number(_summary['pending_orders']),
                        icon: Icons.pending_actions_outlined,
                        color: const Color(0xFF9A6A2C),
                      ),
                      _metricCard(
                        width: cardWidth,
                        title: settings.tr(
                          'إعجابات حالية',
                          'Current favorites',
                        ),
                        value: _number(_summary['active_favorites']),
                        icon: Icons.favorite,
                        color: const Color(0xFFB04E5B),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(
                    settings.tr('الأكثر مشاهدة', 'Most viewed'),
                    settings,
                  ),
                  if (_topViewed.isEmpty)
                    _emptyNote(
                      settings.tr(
                        'لا توجد مشاهدات مسجلة في هذه الفترة بعد.',
                        'No recorded product views for this period yet.',
                      ),
                    )
                  else
                    ..._topViewed.indexed.map(
                      (entry) => _productCard(
                        entry.$2,
                        entry.$1 + 1,
                        isArabic: settings.isArabic,
                        byViews: true,
                      ),
                    ),
                  const SizedBox(height: 20),
                  _sectionTitle(
                    settings.tr('الأكثر طلباً', 'Most requested'),
                    settings,
                  ),
                  if (_topDemand.isEmpty)
                    _emptyNote(
                      settings.tr(
                        'لا توجد طلبات أو إضافات تفاعل كافية للترتيب بعد.',
                        'Not enough order or engagement activity to rank products yet.',
                      ),
                    )
                  else
                    ..._topDemand.indexed.map(
                      (entry) => _productCard(
                        entry.$2,
                        entry.$1 + 1,
                        isArabic: settings.isArabic,
                        byViews: false,
                      ),
                    ),
                  const SizedBox(height: 20),
                  _sectionTitle(
                    settings.tr('سجل النشاط والطلبات', 'Activity and orders'),
                    settings,
                  ),
                  if (_activity.isEmpty)
                    _emptyNote(
                      settings.tr(
                        'ستظهر هنا مشاهدات المنتجات والإعجابات وإضافات السلة وطلبات الشراء الجديدة.',
                        'Product views, likes, cart additions and purchase requests will appear here.',
                      ),
                    )
                  else
                    ..._activity.map((item) => _activityTile(item, settings)),
                  if (_hasMore)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: OutlinedButton.icon(
                        onPressed: _loadingMore
                            ? null
                            : () => _load(reset: false),
                        icon: _loadingMore
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.expand_more),
                        label: Text(
                          settings.tr('تحميل نشاط أقدم', 'Load older activity'),
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    settings.tr(
                      'تُحدّث الصفحة تلقائياً كل دقيقة أثناء فتحها، ويمكن تحديثها يدوياً. تبدأ المشاهدات وتغيّرات الإعجاب وإضافات السلة بعد تشغيل الترحيل؛ أما الإعجابات الحالية والطلبات السابقة فتُقرأ من سجلات المتجر الموجودة. تشمل الطلبات الملغاة كمؤشر اهتمام، وليست مبيعات مكتملة.',
                      'This page refreshes every minute while open; you can also refresh it manually. Views, favorite changes and cart additions start after the migration is applied, while current favorites and historical orders come from existing records. Cancelled orders remain part of the demand signal and are not completed sales.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _metricCard({
    required double width,
    required String title,
    required int value,
    required IconData icon,
    required Color color,
  }) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width.clamp(130, 260),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: color, size: 23),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$value',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: AppTheme.navy,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String title, AppSettings settings) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: AppTheme.gold,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: AppTheme.navy,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _emptyNote(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(text, textAlign: TextAlign.center),
  );

  Widget _productCard(
    Map<String, dynamic> row,
    int rank, {
    required bool isArabic,
    required bool byViews,
  }) {
    final theme = Theme.of(context);
    final views = _number(row['views']);
    final likes = _number(row['likes']);
    final currentLikes = _number(row['active_favorites']);
    final carts = _number(row['cart_adds']);
    final orderCount = _number(row['order_count']);
    final orderUnits = _number(row['order_units']);
    final metrics = isArabic
        ? 'مشاهدة $views · طلب $orderCount ($orderUnits قطعة) · سلة $carts · إعجاب جديد $likes · حالي $currentLikes'
        : '$views views · $orderCount orders ($orderUnits units) · $carts carts · $likes new likes · $currentLikes current';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: const Color(0xFFF4EFE6),
          foregroundColor: AppTheme.navy,
          child: Text('$rank'),
        ),
        title: Text(
          _productName(row, isArabic),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(metrics, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${byViews ? views : orderUnits}',
              style: theme.textTheme.titleMedium?.copyWith(
                color: AppTheme.gold,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              byViews
                  ? (isArabic ? 'مشاهدة' : 'views')
                  : (isArabic ? 'قطعة' : 'units'),
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _activityTile(Map<String, dynamic> item, AppSettings settings) {
    final type = item['event_type']?.toString() ?? '';
    final qty = _number(item['quantity']);
    final isArabic = settings.isArabic;
    final isOrder = type == 'order_placed';
    final label = switch (type) {
      'view' => settings.tr('مشاهدة منتج', 'Product viewed'),
      'favorite_added' => settings.tr('إعجاب جديد', 'New like'),
      'favorite_removed' => settings.tr('إزالة إعجاب', 'Like removed'),
      'cart_added' => settings.tr('إضافة إلى السلة', 'Added to cart'),
      'order_placed' => settings.tr('طلب شراء جديد', 'New purchase request'),
      _ => settings.tr('نشاط منتج', 'Product activity'),
    };
    final icon = switch (type) {
      'view' => Icons.visibility_outlined,
      'favorite_added' => Icons.favorite_outline,
      'favorite_removed' => Icons.heart_broken_outlined,
      'cart_added' => Icons.add_shopping_cart_outlined,
      'order_placed' => Icons.receipt_long_outlined,
      _ => Icons.notifications_none_outlined,
    };
    final time = DateTime.tryParse(item['created_at']?.toString() ?? '');
    final timestamp = time == null ? '' : _formatDate(time.toLocal());
    final orderId = item['order_id']?.toString();
    final orderLabel = isOrder && orderId != null && orderId.length >= 8
        ? '${settings.tr('رقم الطلب', 'Order')} #${orderId.substring(0, 8)}'
        : null;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        onTap: isOrder
            ? () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const OrdersPage()),
              )
            : null,
        leading: CircleAvatar(
          backgroundColor: const Color(0xFFF4EFE6),
          foregroundColor: isOrder ? const Color(0xFF47775F) : AppTheme.gold,
          child: Icon(icon, size: 20),
        ),
        title: Text(
          _productName(item, isArabic),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          [
            label,
            if (type == 'cart_added' || isOrder)
              '${settings.tr('الكمية', 'Qty')}: $qty',
            ?orderLabel,
            if (timestamp.isNotEmpty) timestamp,
          ].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: isOrder ? const Icon(Icons.chevron_right) : null,
      ),
    );
  }

  String _formatDate(DateTime value) {
    String two(int number) => number.toString().padLeft(2, '0');
    return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
  }
}
