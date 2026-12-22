import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/sales_report.dart';
import 'package:lvc_tarmani/core/services/sales_report_export.dart';
import 'package:lvc_tarmani/core/services/sales_report_service.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:lvc_tarmani/features/admin/sales_reports_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _date(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

SalesReport _report(
  DateTime start,
  DateTime end, {
  bool empty = false,
  int? count,
}) {
  final rows = empty
      ? <Map<String, Object?>>[]
      : <Map<String, Object?>>[
          {
            'product_id': '11111111-1111-4111-8111-111111111111',
            'product_name_ar': 'قميص قطني',
            'product_name_en': 'Cotton shirt',
            'selected_color': 'Red',
            'selected_size': 'M',
            'quantity': 5,
            'order_count': 2,
            'estimated_date_units': 1,
          },
          {
            'product_id': '11111111-1111-4111-8111-111111111111',
            'product_name_ar': 'قميص قطني',
            'product_name_en': 'Cotton shirt',
            'selected_color': null,
            'selected_size': 'L',
            'quantity': 3,
            'order_count': 1,
            'estimated_date_units': 2,
          },
        ];
  if (count != null && !empty) {
    rows.clear();
    for (var i = 0; i < count; i++) {
      rows.add({
        'product_id': null,
        'product_name_ar': 'قطعة $i',
        'product_name_en': 'Item $i',
        'selected_color': 'Blue',
        'selected_size': 'S',
        'quantity': 1,
        'order_count': 1,
        'estimated_date_units': 0,
      });
    }
  }
  return SalesReport.fromMap({
    'store_name_ar': 'متجر ترمانيني',
    'generated_at': '2026-12-18T12:05:00Z',
    'timezone': 'Asia/Damascus',
    'basis': 'delivered_at',
    'status': 'delivered',
    'start_date': _date(start),
    'end_date': _date(end),
    'total_units': empty ? 0 : count ?? 8,
    'total_orders': empty ? 0 : count ?? 2,
    'group_count': rows.length,
    'estimated_date_units': empty || count != null ? 0 : 3,
    'rows': rows,
  });
}

class _Service extends SalesReportService {
  _Service()
    : super(
        SupabaseClient(
          'https://unit.invalid',
          'unit-anon-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );
  bool allowed = true;
  bool empty = false;
  bool fail = false;
  int? count;
  int requests = 0;
  DateTime? start;
  DateTime? end;
  Completer<SalesReport>? pending;

  @override
  Future<SalesReport> load({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    requests++;
    start = startDate;
    end = endDate;
    if (fail) throw StateError('private SQL details');
    return pending?.future ??
        Future.value(_report(startDate, endDate, empty: empty, count: count));
  }
}

class _Exporter extends SalesReportExporter {
  int calls = 0;
  bool saved = true;
  SalesReport? report;
  SalesReportPeriod? period;
  Completer<bool>? pending;

  @override
  Future<bool> save(
    SalesReport report, {
    SalesReportPeriod period = SalesReportPeriod.custom,
  }) async {
    calls++;
    this.report = report;
    this.period = period;
    return pending?.future ?? Future.value(saved);
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Service service,
  _Exporter exporter,
) async {
  SharedPreferences.setMockInitialValues({'language': 'en'});
  final settings = AppSettings(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: settings,
      child: MaterialApp(
        home: SalesReportsPage(
          service: service,
          exporter: exporter,
          authorize: () async => service.allowed,
          clock: () => DateTime.utc(2026, 12, 18, 12),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  if (service.pending == null) await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('only admins may load or export a report', (tester) async {
    final service = _Service()..allowed = false;
    final exporter = _Exporter();
    await _pump(tester, service, exporter);
    expect(
      find.text('Sales reports are for administrators only.'),
      findsOneWidget,
    );
    expect(service.requests, 0);
    expect(exporter.calls, 0);
    expect(find.byKey(const ValueKey('sales-export')), findsNothing);
  });

  testWidgets('weekly report shows seven inclusive days and product variants', (
    tester,
  ) async {
    final service = _Service();
    await _pump(tester, service, _Exporter());
    expect(service.start, DateTime(2026, 12, 12));
    expect(service.end, DateTime(2026, 12, 18));
    expect(find.text('متجر ترمانيني'), findsOneWidget);
    expect(find.textContaining('Total units sold: 8'), findsOneWidget);
    expect(find.textContaining('Delivered orders: 2'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('Cotton shirt'), findsNWidgets(2));
    expect(find.text('Red'), findsOneWidget);
    expect(find.text('M'), findsOneWidget);
    expect(find.text('L'), findsOneWidget);
    expect(find.text('Not specified'), findsOneWidget);
    expect(find.textContaining('2026-12-18 15:05'), findsOneWidget);
    expect(find.textContaining('estimated delivery date'), findsOneWidget);
  });

  testWidgets('monthly report uses calendar boundaries not a 30 day shortcut', (
    tester,
  ) async {
    final service = _Service();
    final exporter = _Exporter();
    await _pump(tester, service, exporter);
    await _tap(tester, 'sales-monthly');
    expect(service.start, DateTime(2026, 12, 1));
    expect(service.end, DateTime(2026, 12, 31));
    await _tap(tester, 'sales-export');
    expect(exporter.calls, 1);
    expect(exporter.period, SalesReportPeriod.monthly);
    expect(exporter.report!.startDate, DateTime.utc(2026, 12, 1));
    expect(exporter.report!.endDate, DateTime.utc(2026, 12, 31));
    expect(find.text('Excel report exported'), findsOneWidget);
  });

  testWidgets('empty reports remain valid and can be exported as zero sales', (
    tester,
  ) async {
    final service = _Service()..empty = true;
    final exporter = _Exporter();
    await _pump(tester, service, exporter);
    expect(
      find.text('No units were sold in the selected period.'),
      findsOneWidget,
    );
    await _tap(tester, 'sales-export');
    expect(exporter.report!.totalUnits, 0);
    expect(exporter.report!.rows, isEmpty);
  });

  testWidgets('export cancellation never reports a successful save', (
    tester,
  ) async {
    final service = _Service();
    final exporter = _Exporter()..saved = false;
    await _pump(tester, service, exporter);
    await _tap(tester, 'sales-export');
    expect(exporter.calls, 1);
    expect(find.text('Excel report exported'), findsNothing);
  });

  testWidgets(
    'export rechecks admin access and discards a no longer authorized report',
    (tester) async {
      final service = _Service();
      final exporter = _Exporter();
      await _pump(tester, service, exporter);
      service.allowed = false;
      await _tap(tester, 'sales-export');
      expect(exporter.calls, 0);
      expect(
        find.text('Sales reports are for administrators only.'),
        findsOneWidget,
      );
      expect(find.text('Cotton shirt'), findsNothing);
    },
  );

  testWidgets('failed loads hide private error details and disable export', (
    tester,
  ) async {
    final service = _Service()..fail = true;
    final exporter = _Exporter();
    await _pump(tester, service, exporter);
    expect(find.text('private SQL details'), findsNothing);
    expect(
      find.text('Unable to complete the operation. Please try again.'),
      findsOneWidget,
    );
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('sales-export')),
    );
    expect(button.onPressed, isNull);
    expect(exporter.calls, 0);
  });

  testWidgets('pagination does not truncate the exported report', (
    tester,
  ) async {
    final service = _Service()..count = 25;
    final exporter = _Exporter();
    await _pump(tester, service, exporter);
    expect(find.text('Item 0'), findsOneWidget);
    expect(find.text('Item 24'), findsNothing);
    await _tap(tester, 'sales-export');
    expect(exporter.report!.rows.length, 25);
    expect(exporter.report!.totalUnits, 25);
  });

  testWidgets('a loading report cannot be exported', (tester) async {
    final service = _Service()..pending = Completer<SalesReport>();
    final exporter = _Exporter();
    await _pump(tester, service, exporter);
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('sales-export')),
    );
    expect(button.onPressed, isNull);
    expect(exporter.calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    service.pending!.complete(
      _report(DateTime(2026, 12, 12), DateTime(2026, 12, 18)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('report layout fits a narrow Android screen without overflow', (
    tester,
  ) async {
    tester.view.resetPhysicalSize();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _pump(tester, _Service(), _Exporter());
    expect(tester.takeException(), isNull);
  });
}
