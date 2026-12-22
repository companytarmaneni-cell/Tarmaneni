import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/models/sales_report.dart';
import 'package:lvc_tarmani/core/services/sales_report_export.dart';
import 'package:xml/xml.dart';

SalesReport _sampleReport() => SalesReport.fromMap({
  'store_name_ar': 'متجر ترمانيني',
  'generated_at': '2026-12-18T12:05:00Z',
  'timezone': 'Asia/Damascus',
  'basis': 'delivered_at',
  'status': 'delivered',
  'start_date': '2026-12-01',
  'end_date': '2026-12-31',
  'total_units': 5,
  'total_orders': 2,
  'group_count': 1,
  'estimated_date_units': 1,
  'rows': [
    {
      'product_id': '11111111-1111-4111-8111-111111111111',
      'product_name_ar': 'قميص قطني',
      'product_name_en': '=HYPERLINK("https://example.invalid")',
      'selected_color': 'أزرق & أبيض',
      'selected_size': 'M',
      'quantity': 5,
      'order_count': 2,
      'estimated_date_units': 1,
    },
  ],
});

void main() {
  test('creates a readable RTL OOXML workbook with report metadata', () {
    final exporter = SalesReportExporter();
    final report = _sampleReport();
    final bytes = exporter.buildBytes(
      report,
      period: SalesReportPeriod.monthly,
    );
    final archive = ZipDecoder().decodeBytes(bytes);

    expect(
      archive.files.map((file) => file.name),
      containsAll([
        '[Content_Types].xml',
        'xl/workbook.xml',
        'xl/styles.xml',
        'xl/worksheets/sheet1.xml',
        'docProps/core.xml',
      ]),
    );
    String content(String path) =>
        utf8.decode(archive.findFile(path)!.content as List<int>);

    final workbook = XmlDocument.parse(content('xl/workbook.xml'));
    expect(workbook.toXmlString(), contains('القطع المباعة'));
    final properties = XmlDocument.parse(content('docProps/core.xml'));
    expect(properties.toXmlString(), contains('متجر ترمانيني'));
    expect(properties.toXmlString(), contains('شهري'));

    final sheet = XmlDocument.parse(content('xl/worksheets/sheet1.xml'));
    final view = sheet.descendantElements.firstWhere(
      (element) => element.name.local == 'sheetView',
    );
    expect(view.getAttribute('rightToLeft'), '1');
    expect(sheet.toXmlString(), contains('2026-12-01'));
    expect(sheet.toXmlString(), contains('2026-12-31'));
    expect(sheet.toXmlString(), contains('2026-12-18 15:05:00'));
    expect(sheet.toXmlString(), contains('إجمالي القطع المباعة'));
    expect(sheet.toXmlString(), contains('قميص قطني'));
    expect(sheet.toXmlString(), contains('أزرق &amp; أبيض'));
    expect(sheet.toXmlString(), contains('=HYPERLINK'));
    expect(
      sheet.descendantElements.where((element) => element.name.local == 'f'),
      isEmpty,
      reason:
          'untrusted snapshot text remains an inline string, never a formula',
    );

    expect(
      exporter.fileName(report),
      'Store_Tarmanini_sales_2026-12-01_2026-12-31.xlsx',
    );
  });
}
