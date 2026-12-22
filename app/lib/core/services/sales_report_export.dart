import 'package:archive/archive.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:xml/xml.dart';

import '../models/sales_report.dart';

/// Creates genuine Office Open XML workbooks, not CSV/HTML renamed to .xlsx.
///
/// The excel package currently depends on archive 3.x, incompatible with the
/// app's image package (archive 4.x). This small OOXML writer avoids overrides
/// and emits only explicitly typed text and integer cells, with no formulas.
class SalesReportExporter {
  static const _spreadsheet =
      'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  static const _relationships =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  static const _mime =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  static const _sheetName = 'القطع المباعة';

  String fileName(SalesReport report) =>
      'Store_Tarmanini_sales_${SalesReportDates.formatDate(report.startDate)}_'
      '${SalesReportDates.formatDate(report.endDate)}.xlsx';

  Uint8List buildBytes(
    SalesReport report, {
    SalesReportPeriod period = SalesReportPeriod.custom,
  }) {
    // An XLSX worksheet supports 1,048,576 rows. Leave room for all metadata,
    // headings, totals and notes rather than silently truncating server rows.
    if (report.rows.length > 1048558) {
      throw StateError('Sales report exceeds XLSX worksheet capacity');
    }
    final archive = Archive();
    void add(String path, String xml) {
      archive.addFile(ArchiveFile.string(path, xml));
    }

    add('[Content_Types].xml', _contentTypes);
    add('_rels/.rels', _rootRelationships);
    add('docProps/core.xml', _coreProperties(report, period));
    add('docProps/app.xml', _appProperties);
    add('xl/workbook.xml', _workbook);
    add('xl/_rels/workbook.xml.rels', _workbookRelationships);
    add('xl/styles.xml', _styles);
    add('xl/worksheets/sheet1.xml', _worksheet(report, period));
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  /// Returns false if the picker is cancelled (or reports no saved location).
  ///
  /// Android/iOS use the native Save As picker, never an invisible private app
  /// directory. file_saver 0.3.1 has no web saveAs, so web uses its real browser
  /// download implementation. Web true means handed to the browser; browsers
  /// cannot report whether the user later cancels a download. Linux saveAs is
  /// unsupported by this SDK-compatible plugin and is deliberately not faked.
  Future<bool> save(
    SalesReport report, {
    SalesReportPeriod period = SalesReportPeriod.custom,
  }) async {
    final bytes = buildBytes(report, period: period);
    final name = fileName(report);
    final baseName = name.substring(0, name.length - '.xlsx'.length);
    final saver = FileSaver.instance;
    final location = kIsWeb
        ? await saver.saveFile(
            name: baseName,
            bytes: bytes,
            fileExtension: 'xlsx',
            mimeType: MimeType.custom,
            customMimeType: _mime,
          )
        : await saver.saveAs(
            name: baseName,
            bytes: bytes,
            fileExtension: 'xlsx',
            mimeType: MimeType.custom,
            customMimeType: _mime,
          );
    return location != null && location.trim().isNotEmpty;
  }

  static String _periodName(SalesReportPeriod period) => switch (period) {
    SalesReportPeriod.weekly => 'أسبوعي',
    SalesReportPeriod.monthly => 'شهري',
    SalesReportPeriod.custom => 'فترة مخصصة',
  };

  static String _worksheet(SalesReport report, SalesReportPeriod period) {
    final builder = XmlBuilder()..declaration(encoding: 'UTF-8');
    final merges = <String>[];
    final lastDataRow = 13 + report.rows.length;
    final totalsRow = lastDataRow + 1;
    final lastRow = totalsRow + 2;
    final start = SalesReportDates.formatDate(report.startDate);
    final end = SalesReportDates.formatDate(report.endDate);
    final nextDay = SalesReportDates.formatDate(
      report.endDate.add(const Duration(days: 1)),
    );

    void cell(String ref, Object value, {int style = 0}) {
      builder.element(
        'c',
        attributes: {
          'r': ref,
          's': '$style',
          't': value is int ? 'n' : 'inlineStr',
        },
        nest: () {
          if (value is int) {
            builder.element('v', nest: '$value');
          } else {
            // inlineStr never becomes a formula, even for =,+,-,@ prefixes.
            // The XML builder escapes markup, while _xmlText removes controls
            // XML 1.0 cannot represent and rejects Excel's cell-length overflow.
            builder.element(
              'is',
              nest: () => builder.element(
                't',
                attributes: {'xml:space': 'preserve'},
                nest: _xmlText(value.toString()),
              ),
            );
          }
        },
      );
    }

    void row(
      int number,
      List<Object> values, {
      int style = 0,
      int height = 28,
    }) {
      builder.element(
        'row',
        attributes: {'r': '$number', 'ht': '$height', 'customHeight': '1'},
        nest: () {
          for (var index = 0; index < values.length; index++) {
            cell(
              '${String.fromCharCode(65 + index)}$number',
              values[index],
              style: style,
            );
          }
        },
      );
    }

    void mergedLine(int number, String text, {int style = 0, int height = 28}) {
      row(number, [text], style: style, height: height);
      merges.add('A$number:G$number');
    }

    void summary(int number, String label, int value) {
      builder.element(
        'row',
        attributes: {'r': '$number', 'ht': '26', 'customHeight': '1'},
        nest: () {
          cell('A$number', label, style: 3);
          cell('E$number', value, style: 4);
        },
      );
      merges.addAll(['A$number:D$number', 'E$number:G$number']);
    }

    builder.element(
      'worksheet',
      namespaces: {_spreadsheet: ''},
      nest: () {
        builder.element('dimension', attributes: {'ref': 'A1:G$lastRow'});
        builder.element(
          'sheetViews',
          nest: () {
            builder.element(
              'sheetView',
              attributes: {
                'workbookViewId': '0',
                'rightToLeft': '1',
                'showGridLines': '0',
              },
              nest: () {
                builder.element(
                  'pane',
                  attributes: {
                    'ySplit': '13',
                    'topLeftCell': 'A14',
                    'activePane': 'bottomLeft',
                    'state': 'frozen',
                  },
                );
                builder.element(
                  'selection',
                  attributes: {
                    'pane': 'bottomLeft',
                    'activeCell': 'A14',
                    'sqref': 'A14',
                  },
                );
              },
            );
          },
        );
        builder.element(
          'sheetFormatPr',
          attributes: {'defaultRowHeight': '24'},
        );
        builder.element(
          'cols',
          nest: () {
            const widths = [32, 32, 18, 16, 18, 18, 23];
            for (var index = 0; index < widths.length; index++) {
              builder.element(
                'col',
                attributes: {
                  'min': '${index + 1}',
                  'max': '${index + 1}',
                  'width': '${widths[index]}',
                  'customWidth': '1',
                },
              );
            }
          },
        );
        builder.element(
          'sheetData',
          nest: () {
            mergedLine(1, 'متجر ترمانيني', style: 1, height: 40);
            mergedLine(
              2,
              'تقرير القطع المباعة — ${_periodName(period)}',
              style: 2,
              height: 34,
            );
            mergedLine(3, 'من (شامل): $start — بداية اليوم 00:00:00', style: 6);
            mergedLine(
              4,
              'إلى (شامل): $end — نهاية اليوم؛ قبل $nextDay 00:00:00 حصراً',
              style: 6,
              height: 34,
            );
            mergedLine(
              5,
              'تاريخ الإنشاء (الخادم): '
              '${SalesReportDates.formatGenerated(report.generatedAt)}',
              style: 6,
            );
            mergedLine(
              6,
              'توقيت الفترة: Asia/Damascus (UTC+03:00) | '
              'أساس الحساب: تاريخ التسليم (delivered_at) | '
              'تم التسليم (delivered) فقط؛ تُستبعد الملغاة والمعلقة',
              style: 6,
              height: 36,
            );
            mergedLine(
              7,
              report.hasEstimatedDates
                  ? 'تنبيه: تشمل الفترة ${report.estimatedDateUnits} قطعة '
                        'بتاريخ تسليم تقديري من السجلات التاريخية؛ '
                        'لا تعني تواريخ تسليم مؤكدة.'
                  : 'تواريخ التسليم: لا توجد قطع ذات تاريخ تقديري في هذه الفترة.',
              style: 5,
              height: 34,
            );
            summary(8, 'إجمالي القطع المباعة', report.totalUnits);
            summary(
              9,
              'إجمالي الطلبات المسلمة (دون تكرار)',
              report.totalOrders,
            );
            summary(10, 'عدد مجموعات المنتجات والمتغيرات', report.groupCount);
            summary(
              11,
              'قطع ذات تاريخ تسليم تقديري',
              report.estimatedDateUnits,
            );
            mergedLine(
              12,
              'قد يظهر الطلب نفسه في أكثر من مجموعة؛ '
              'لا يُجمع عدد طلبات الصفوف للحصول على إجمالي الطلبات.',
              style: 6,
            );
            row(
              13,
              [
                'اسم المنتج بالعربية',
                'Product name (English)',
                'اللون',
                'المقاس',
                'الكمية (قطعة)',
                'عدد الطلبات',
                'قطع بتاريخ تقديري',
              ],
              style: 3,
              height: 34,
            );
            for (var index = 0; index < report.rows.length; index++) {
              final item = report.rows[index];
              row(
                14 + index,
                [
                  item.nameAr,
                  item.nameEn,
                  item.color ?? '—',
                  item.size ?? '—',
                  item.quantity,
                  item.orderCount,
                  item.estimatedDateUnits,
                ],
                style: index.isEven ? 0 : 7,
                height: 34,
              );
            }
            builder.element(
              'row',
              attributes: {'r': '$totalsRow', 'ht': '30', 'customHeight': '1'},
              nest: () {
                cell('A$totalsRow', 'الإجمالي (الطلبات دون تكرار)', style: 3);
                cell('E$totalsRow', report.totalUnits, style: 4);
                cell('F$totalsRow', report.totalOrders, style: 4);
                cell('G$totalsRow', report.estimatedDateUnits, style: 4);
              },
            );
            merges.add('A$totalsRow:D$totalsRow');
            mergedLine(
              totalsRow + 1,
              report.rows.isEmpty
                  ? 'لا توجد قطع مباعة مسلمة ضمن الفترة المطلوبة.'
                  : 'الأسماء والألوان والمقاسات مأخوذة من لقطات الطلبات '
                        'التاريخية، وليست من بيانات الكتالوج الحالية.',
              style: 6,
            );
            mergedLine(
              lastRow,
              'متجر ترمانيني | تقرير كميات فقط — '
              'لا يتضمن بيانات العملاء أو الأسعار أو التكاليف أو المبالغ.',
              style: 6,
            );
          },
        );
        builder.element(
          'autoFilter',
          attributes: {'ref': 'A13:G${lastDataRow < 13 ? 13 : lastDataRow}'},
        );
        builder.element(
          'mergeCells',
          attributes: {'count': '${merges.length}'},
          nest: () {
            for (final ref in merges) {
              builder.element('mergeCell', attributes: {'ref': ref});
            }
          },
        );
        builder.element(
          'printOptions',
          attributes: {'horizontalCentered': '1'},
        );
        builder.element(
          'pageMargins',
          attributes: {
            'left': '0.3',
            'right': '0.3',
            'top': '0.5',
            'bottom': '0.5',
            'header': '0.2',
            'footer': '0.2',
          },
        );
        builder.element(
          'pageSetup',
          attributes: {
            'paperSize': '9',
            'orientation': 'landscape',
            'fitToWidth': '1',
            'fitToHeight': '0',
          },
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static String _xmlText(String value) {
    final clean = String.fromCharCodes(
      value.runes.where(
        (rune) =>
            rune == 9 ||
            rune == 10 ||
            rune == 13 ||
            (rune >= 0x20 && rune <= 0xd7ff) ||
            (rune >= 0xe000 && rune <= 0xfffd) ||
            (rune >= 0x10000 && rune <= 0x10ffff),
      ),
    );
    if (clean.length > 32767) {
      throw StateError('Sales report text exceeds Excel cell capacity');
    }
    // Literal OOXML escape-looking text must not be decoded as a control by
    // Excel. This replacement is not a formula escape: cells stay inlineStr.
    return clean.replaceAllMapped(
      RegExp(r'_x[0-9a-fA-F]{4}_'),
      (match) => '_x005F_${match[0]!.substring(1)}',
    );
  }

  static String _coreProperties(SalesReport report, SalesReportPeriod period) {
    final builder = XmlBuilder()..declaration(encoding: 'UTF-8');
    builder.element(
      'cp:coreProperties',
      attributes: {
        'xmlns:cp':
            'http://schemas.openxmlformats.org/package/2006/metadata/core-properties',
        'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
        'xmlns:dcterms': 'http://purl.org/dc/terms/',
        'xmlns:xsi': 'http://www.w3.org/2001/XMLSchema-instance',
      },
      nest: () {
        builder.element(
          'dc:title',
          nest: 'متجر ترمانيني — تقرير القطع المباعة',
        );
        builder.element('dc:creator', nest: 'متجر ترمانيني');
        builder.element('dc:subject', nest: _periodName(period));
        builder.element(
          'dc:description',
          nest:
              '${SalesReportDates.formatDate(report.startDate)} / '
              '${SalesReportDates.formatDate(report.endDate)}; '
              'Asia/Damascus UTC+03:00; delivered_at; delivered only',
        );
        builder.element(
          'dcterms:created',
          attributes: {'xsi:type': 'dcterms:W3CDTF'},
          nest: report.generatedAt.toUtc().toIso8601String(),
        );
      },
    );
    return builder.buildDocument().toXmlString();
  }

  static const _contentTypes = '''<?xml version="1.0" encoding="UTF-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
<Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
<Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
</Types>''';

  static const _rootRelationships =
      '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="$_relationships/officeDocument" Target="xl/workbook.xml"/>
<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>
<Relationship Id="rId3" Type="$_relationships/extended-properties" Target="docProps/app.xml"/>
</Relationships>''';

  static const _workbook =
      '''<?xml version="1.0" encoding="UTF-8"?>
<workbook xmlns="$_spreadsheet" xmlns:r="$_relationships">
<bookViews><workbookView/></bookViews>
<sheets><sheet name="$_sheetName" sheetId="1" r:id="rId1"/></sheets>
<definedNames><definedName name="_xlnm.Print_Titles" localSheetId="0">'$_sheetName'!\$1:\$13</definedName></definedNames>
</workbook>''';

  static const _workbookRelationships =
      '''<?xml version="1.0" encoding="UTF-8"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="$_relationships/worksheet" Target="worksheets/sheet1.xml"/>
<Relationship Id="rId2" Type="$_relationships/styles" Target="styles.xml"/>
</Relationships>''';

  static const _appProperties = '''<?xml version="1.0" encoding="UTF-8"?>
<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">
<Application>Store Tarmanini</Application><Company>متجر ترمانيني</Company>
</Properties>''';

  // Style indexes: 0 body, 1 brand, 2 heading, 3 gold table/summary,
  // 4 native count total, 5 warning, 6 metadata, 7 alternating body.
  static const _styles =
      '''<?xml version="1.0" encoding="UTF-8"?>
<styleSheet xmlns="$_spreadsheet">
<fonts count="4">
<font><sz val="11"/><color rgb="FF172B4D"/><name val="Arial"/><family val="2"/></font>
<font><b/><sz val="22"/><color rgb="FFD5B66F"/><name val="Arial"/><family val="2"/></font>
<font><b/><sz val="14"/><color rgb="FF172B4D"/><name val="Arial"/><family val="2"/></font>
<font><b/><sz val="11"/><color rgb="FF172B4D"/><name val="Arial"/><family val="2"/></font>
</fonts>
<fills count="6">
<fill><patternFill patternType="none"/></fill>
<fill><patternFill patternType="gray125"/></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FF172B4D"/><bgColor indexed="64"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFD5B66F"/><bgColor indexed="64"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFFFF5DD"/><bgColor indexed="64"/></patternFill></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFF0F3F8"/><bgColor indexed="64"/></patternFill></fill>
</fills>
<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>
<border><left/><right/><top/><bottom style="thin"><color rgb="FFDCE2EC"/></bottom><diagonal/></border></borders>
<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
<cellXfs count="8">
<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
<xf numFmtId="0" fontId="3" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
<xf numFmtId="1" fontId="3" fillId="5" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyAlignment="1"><alignment horizontal="center" vertical="center" readingOrder="2"/></xf>
<xf numFmtId="0" fontId="3" fillId="4" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
<xf numFmtId="0" fontId="0" fillId="5" borderId="1" xfId="0" applyFill="1" applyAlignment="1"><alignment horizontal="right" vertical="center" wrapText="1" readingOrder="2"/></xf>
</cellXfs>
<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
</styleSheet>''';
}
