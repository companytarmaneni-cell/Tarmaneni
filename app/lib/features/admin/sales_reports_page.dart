import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_theme.dart';
import '../../core/models/sales_report.dart';
import '../../core/services/admin_service.dart';
import '../../core/services/error_messages.dart';
import '../../core/services/sales_report_export.dart';
import '../../core/services/sales_report_service.dart';
import '../../core/settings/app_settings.dart';
import '../auth/language_action.dart';

class SalesReportsPage extends StatefulWidget {
  const SalesReportsPage({
    super.key,
    this.service,
    this.exporter,
    this.authorize,
    this.clock,
  });

  final SalesReportService? service;
  final SalesReportExporter? exporter;
  final Future<bool> Function()? authorize;
  final DateTime Function()? clock;

  @override
  State<SalesReportsPage> createState() => _SalesReportsPageState();
}

class _SalesReportsPageState extends State<SalesReportsPage> {
  late final SalesReportService _service;
  late final SalesReportExporter _exporter;
  StreamSubscription<AuthState>? _authSubscription;
  SalesReportPeriod _period = SalesReportPeriod.weekly;
  SalesReportPeriod _reportPeriod = SalesReportPeriod.weekly;
  late DateTime _anchor;
  late DateTime _start;
  late DateTime _end;
  SalesReport? _report;
  Object? _error;
  bool _checking = true;
  bool _authorized = false;
  bool _loading = false;
  bool _exporting = false;
  int _revision = 0;
  int _page = 0;
  static const _pageSize = 20;

  bool get _locked => _checking || _loading || _exporting;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? SalesReportService(Supabase.instance.client);
    _exporter = widget.exporter ?? SalesReportExporter();
    final now = (widget.clock?.call() ?? DateTime.now()).toUtc().add(
      const Duration(hours: 3),
    );
    _anchor = DateTime(now.year, now.month, now.day);
    _setRange();
    if (widget.service == null) {
      _authSubscription = Supabase.instance.client.auth.onAuthStateChange
          .listen((event) {
            if (event.session == null && mounted) {
              ++_revision;
              setState(() {
                _authorized = false;
                _checking = false;
                _loading = false;
                _report = null;
              });
            }
          });
    }
    _checkAccess();
  }

  Future<bool> _authorize() =>
      widget.authorize?.call() ??
      AdminService(Supabase.instance.client).isAdmin();

  void _setRange() {
    if (_period == SalesReportPeriod.monthly) {
      _start = DateTime(_anchor.year, _anchor.month, 1);
      _end = DateTime(_anchor.year, _anchor.month + 1, 0);
    } else if (_period == SalesReportPeriod.weekly) {
      _end = _anchor;
      _start = DateTime(_anchor.year, _anchor.month, _anchor.day - 6);
    }
  }

  Future<void> _checkAccess() async {
    final revision = ++_revision;
    setState(() {
      _checking = true;
      _authorized = false;
      _report = null;
      _error = null;
    });
    try {
      final allowed = await _authorize();
      if (!mounted || revision != _revision) return;
      setState(() {
        _authorized = allowed;
        _checking = false;
      });
      if (allowed) await _load();
    } catch (error) {
      if (!mounted || revision != _revision) return;
      setState(() {
        _checking = false;
        _error = error;
      });
    }
  }

  Future<void> _load() async {
    if (!_authorized || _exporting) return;
    final start = _start;
    final end = _end;
    final days = DateTime.utc(
      end.year,
      end.month,
      end.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    if (days < 0 || days > 365) {
      setState(() {
        _report = null;
        _error = StateError('invalid_report_range');
      });
      return;
    }
    final revision = ++_revision;
    final period = _period;
    setState(() {
      _loading = true;
      _report = null;
      _error = null;
      _page = 0;
    });
    try {
      final report = await _service.load(startDate: start, endDate: end);
      if (!mounted || revision != _revision || !_authorized) return;
      setState(() {
        _report = report;
        _reportPeriod = period;
      });
    } catch (error) {
      if (mounted && revision == _revision) setState(() => _error = error);
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  Future<void> _selectPeriod(SalesReportPeriod period) async {
    if (_locked) return;
    if (period == SalesReportPeriod.custom) {
      await _pickCustomRange();
      return;
    }
    setState(() {
      _period = period;
      _setRange();
    });
    await _load();
  }

  Future<void> _pickAnchor() async {
    if (_locked) return;
    final chosen = await showDatePicker(
      context: context,
      initialDate: _anchor,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
    );
    if (!mounted || chosen == null) return;
    setState(() {
      _anchor = DateUtils.dateOnly(chosen);
      _setRange();
    });
    await _load();
  }

  Future<void> _pickCustomRange() async {
    if (_locked) return;
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: DateTimeRange(start: _start, end: _end),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _period = SalesReportPeriod.custom;
      _start = DateUtils.dateOnly(selected.start);
      _end = DateUtils.dateOnly(selected.end);
      _anchor = _end;
    });
    await _load();
  }

  Future<void> _export() async {
    final report = _report;
    final period = _reportPeriod;
    if (report == null || _locked || !_authorized) return;
    setState(() {
      _exporting = true;
      _error = null;
    });
    try {
      if (!await _authorize()) {
        if (mounted) {
          setState(() {
            _authorized = false;
            _report = null;
          });
        }
        return;
      }
      if (!mounted || !_authorized || !identical(report, _report)) return;
      final saved = await _exporter.save(report, period: period);
      if (saved && mounted) {
        final settings = context.read<AppSettings>();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              settings.tr('تم تصدير تقرير Excel', 'Excel report exported'),
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _date(DateTime value) => DateFormat('yyyy-MM-dd').format(value);
  String _number(int value, AppSettings settings) =>
      NumberFormat.decimalPattern(
        settings.isArabic ? 'ar' : 'en',
      ).format(value);

  String _errorText(Object error, AppSettings settings) {
    if (error is StateError && error.message == 'invalid_report_range') {
      return settings.tr(
        'اختر فترة صحيحة لا تتجاوز 366 يوماً.',
        'Choose a valid period of at most 366 days.',
      );
    }
    if (error is PostgrestException &&
        const {'PGRST202', '42883', '42703'}.contains(error.code)) {
      return settings.tr(
        'يلزم تطبيق ترحيل تقارير المبيعات على قاعدة البيانات أولاً.',
        'Apply the sales reports database migration first.',
      );
    }
    return friendlyError(error, settings.isArabic);
  }

  @override
  void dispose() {
    ++_revision;
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return Scaffold(
      appBar: AppBar(
        title: Text(settings.tr('تقارير المبيعات', 'Sales reports')),
        actions: [LanguageAction(enabled: !_locked)],
      ),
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
                              'تقارير المبيعات مخصصة للمدير فقط.',
                              'Sales reports are for administrators only.',
                            )
                          : _errorText(_error!, settings),
                      textAlign: TextAlign.center,
                    ),
                    TextButton(
                      onPressed: _checkAccess,
                      child: Text(settings.tr('إعادة التحقق', 'Check again')),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _locked ? () async {} : _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                children: [
                  Text(
                    'متجر ترمانيني',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: AppTheme.navy,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    settings.tr(
                      'إحصائية القطع المباعة حسب اسم القطعة واللون والقياس.',
                      'Sold units grouped by product name, color and size.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    settings.tr(
                      'تُحتسب الطلبات التي تم تسليمها فقط، حسب تاريخ التسليم بتوقيت دمشق. لا تُحتسب المعلّقة أو الملغاة.',
                      'Only delivered orders are counted, by delivery date in Damascus time. Pending and cancelled orders are excluded.',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('sales-weekly'),
                        label: Text(
                          settings.tr('أسبوعي (7 أيام)', 'Weekly (7 days)'),
                        ),
                        selected: _period == SalesReportPeriod.weekly,
                        onSelected: _locked
                            ? null
                            : (_) => _selectPeriod(SalesReportPeriod.weekly),
                      ),
                      ChoiceChip(
                        key: const ValueKey('sales-monthly'),
                        label: Text(settings.tr('شهري', 'Monthly')),
                        selected: _period == SalesReportPeriod.monthly,
                        onSelected: _locked
                            ? null
                            : (_) => _selectPeriod(SalesReportPeriod.monthly),
                      ),
                      ChoiceChip(
                        key: const ValueKey('sales-custom'),
                        label: Text(settings.tr('فترة مخصصة', 'Custom period')),
                        selected: _period == SalesReportPeriod.custom,
                        onSelected: _locked
                            ? null
                            : (_) => _selectPeriod(SalesReportPeriod.custom),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_period != SalesReportPeriod.custom)
                    OutlinedButton.icon(
                      onPressed: _locked ? null : _pickAnchor,
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        _period == SalesReportPeriod.monthly
                            ? settings.tr(
                                'اختيار الشهر: ${DateFormat('yyyy-MM').format(_anchor)}',
                                'Choose month: ${DateFormat('yyyy-MM').format(_anchor)}',
                              )
                            : settings.tr(
                                'الأسبوع المنتهي في ${_date(_anchor)}',
                                'Week ending ${_date(_anchor)}',
                              ),
                      ),
                    ),
                  Text(
                    '${settings.tr('من', 'From')} ${_date(_start)}  ${settings.tr('إلى', 'to')} ${_date(_end)}',
                    key: const ValueKey('sales-requested-range'),
                  ),
                  Text(
                    settings.tr(
                      'الفترة شاملة ليومي البداية والنهاية بتوقيت دمشق.',
                      'Both dates are included, in Damascus time.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const ValueKey('sales-export'),
                    onPressed: _locked || _report == null ? null : _export,
                    icon: const Icon(Icons.file_download_outlined),
                    label: Text(
                      _exporting
                          ? settings.tr('جارٍ التصدير...', 'Exporting…')
                          : settings.tr('تصدير Excel', 'Export Excel'),
                    ),
                  ),
                  if (_loading || _exporting) const LinearProgressIndicator(),
                  if (_error != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _errorText(_error!, settings),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            TextButton(
                              onPressed: _locked ? null : _load,
                              child: Text(
                                settings.tr('إعادة المحاولة', 'Retry'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_report case final report?)
                    ..._reportContent(report, settings),
                ],
              ),
            ),
    );
  }

  List<Widget> _reportContent(SalesReport report, AppSettings settings) {
    final generated = report.generatedAt.toUtc().add(const Duration(hours: 3));
    final totalPages = (report.rows.length / _pageSize).ceil();
    final offset = _page * _pageSize;
    final rows = report.rows.skip(offset).take(_pageSize).toList();
    return [
      const SizedBox(height: 16),
      Text(
        '${settings.tr('تاريخ التقرير', 'Report generated')}: ${DateFormat('yyyy-MM-dd HH:mm').format(generated)} — ${settings.tr('توقيت دمشق', 'Damascus time')}',
        key: const ValueKey('sales-generated-date'),
      ),
      Text(
        '${settings.tr('فترة التقرير', 'Report period')}: ${_date(report.startDate)} — ${_date(report.endDate)}',
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              Text(
                '${settings.tr('إجمالي القطع المباعة', 'Total units sold')}: ${_number(report.totalUnits, settings)}',
                key: const ValueKey('sales-total-units'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                '${settings.tr('عدد الطلبات المسلّمة', 'Delivered orders')}: ${_number(report.totalOrders, settings)}',
                key: const ValueKey('sales-total-orders'),
              ),
            ],
          ),
        ),
      ),
      if (report.estimatedDateUnits > 0)
        Card(
          color: const Color(0xFFFFF3CD),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              settings.tr(
                'يتضمن التقرير ${_number(report.estimatedDateUnits, settings)} قطعة من طلبات قديمة بتاريخ تسليم تقديري مستند إلى آخر تحديث للطلب.',
                'Includes ${_number(report.estimatedDateUnits, settings)} units from historical orders with an estimated delivery date based on the order’s last update.',
              ),
            ),
          ),
        ),
      if (report.rows.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(
            settings.tr(
              'لا توجد قطع مباعة ضمن الفترة المحددة.',
              'No units were sold in the selected period.',
            ),
            textAlign: TextAlign.center,
          ),
        )
      else ...[
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowColor: const WidgetStatePropertyAll(Color(0xFFF4EFE6)),
            columns: [
              const DataColumn(label: Text('#')),
              DataColumn(
                label: Text(settings.tr('اسم القطعة', 'Product name')),
              ),
              DataColumn(label: Text(settings.tr('اللون', 'Color'))),
              DataColumn(label: Text(settings.tr('القياس', 'Size'))),
              DataColumn(
                label: Text(settings.tr('القطع المباعة', 'Units sold')),
                numeric: true,
              ),
              DataColumn(
                label: Text(settings.tr('الطلبات', 'Orders')),
                numeric: true,
              ),
            ],
            rows: [
              for (var index = 0; index < rows.length; index++)
                DataRow(
                  cells: [
                    DataCell(Text('${offset + index + 1}')),
                    DataCell(
                      SizedBox(
                        width: 180,
                        child: Text(
                          settings.isArabic
                              ? rows[index].nameAr
                              : rows[index].nameEn,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    DataCell(
                      Text(
                        rows[index].color?.trim().isNotEmpty == true
                            ? rows[index].color!
                            : settings.tr('غير محدد', 'Not specified'),
                      ),
                    ),
                    DataCell(
                      Text(
                        rows[index].size?.trim().isNotEmpty == true
                            ? rows[index].size!
                            : settings.tr('غير محدد', 'Not specified'),
                      ),
                    ),
                    DataCell(
                      Text(
                        _number(rows[index].quantity, settings),
                        key: ValueKey('sales-quantity-${offset + index}'),
                      ),
                    ),
                    DataCell(Text(_number(rows[index].orderCount, settings))),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          settings.tr(
            'قد يظهر الطلب الواحد في أكثر من صف إذا تضمن ألواناً أو قياسات مختلفة. إجمالي الطلبات أعلاه دون تكرار.',
            'An order may appear in several rows for different colors or sizes. The order total above is deduplicated.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (totalPages > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: _page == 0 || _locked
                    ? null
                    : () => setState(() => _page--),
                icon: const Icon(Icons.chevron_left),
                tooltip: settings.tr('السابق', 'Previous'),
              ),
              Text('${_page + 1} / $totalPages'),
              IconButton(
                onPressed: _page + 1 >= totalPages || _locked
                    ? null
                    : () => setState(() => _page++),
                icon: const Icon(Icons.chevron_right),
                tooltip: settings.tr('التالي', 'Next'),
              ),
            ],
          ),
        Text(
          settings.tr(
            'يشمل ملف Excel كامل التقرير، وليس الصفحة الظاهرة فقط.',
            'The Excel file includes the entire report, not only the visible page.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ];
  }
}
