/// Reporting periods are labels; the explicit inclusive date range is authoritative.
enum SalesReportPeriod { weekly, monthly, custom }

/// Damascus uses UTC+03:00. Calendar dates are represented as UTC midnight
/// carriers, not instants; this avoids dependence on the device's timezone/DST.
abstract final class SalesReportDates {
  static const timezone = 'Asia/Damascus';
  static const offset = Duration(hours: 3);

  static DateTime dateOnly(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);

  /// The returned UTC carrier contains Damascus wall-clock components. Do not
  /// use it as an instant; [DateTime.toUtc] on the original instant is unchanged.
  static DateTime inDamascus(DateTime instant) => instant.toUtc().add(offset);

  static DateTime today({DateTime? now}) =>
      dateOnly(inDamascus(now ?? DateTime.now()));

  static String formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static String formatGenerated(DateTime instant) {
    final wall = inDamascus(instant);
    return '${formatDate(wall)} '
        '${wall.hour.toString().padLeft(2, '0')}:'
        '${wall.minute.toString().padLeft(2, '0')}:'
        '${wall.second.toString().padLeft(2, '0')} '
        'UTC+03:00 ($timezone)';
  }
}

/// Inclusive Damascus calendar dates, limited to 366 days by the RPC contract.
class SalesReportRange {
  factory SalesReportRange({required DateTime start, required DateTime end}) {
    final first = SalesReportDates.dateOnly(start);
    final last = SalesReportDates.dateOnly(end);
    if (first.year < 1 || last.year > 9999 || last.isBefore(first)) {
      throw ArgumentError('Invalid sales report date range');
    }
    if (last.difference(first).inDays + 1 > 366) {
      throw ArgumentError('Sales reports support at most 366 inclusive days');
    }
    return SalesReportRange._(first, last);
  }

  const SalesReportRange._(this.start, this.end);

  factory SalesReportRange.custom({
    required DateTime start,
    required DateTime end,
  }) => SalesReportRange(start: start, end: end);

  /// The trailing seven calendar days, including the selected anchor date.
  factory SalesReportRange.weekly(DateTime anchor) {
    final end = SalesReportDates.dateOnly(anchor);
    return SalesReportRange(
      start: end.subtract(const Duration(days: 6)),
      end: end,
    );
  }

  /// The entire calendar month, including leap-year February when applicable.
  factory SalesReportRange.monthly(DateTime anchor) => SalesReportRange(
    start: DateTime.utc(anchor.year, anchor.month),
    end: DateTime.utc(anchor.year, anchor.month + 1, 0),
  );

  final DateTime start;
  final DateTime end;
  int get inclusiveDays => end.difference(start).inDays + 1;
}

class SalesReportRow {
  const SalesReportRow._({
    required this.productId,
    required this.nameAr,
    required this.nameEn,
    required this.color,
    required this.size,
    required this.quantity,
    required this.orderCount,
    required this.estimatedDateUnits,
  });

  factory SalesReportRow.fromMap(Map<String, dynamic> map) {
    final productId = _nullableString(map, 'product_id');
    if (productId != null &&
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(productId)) {
      throw const FormatException('Invalid report product_id');
    }
    final quantity = _nonNegativeInt(map, 'quantity');
    final orders = _nonNegativeInt(map, 'order_count');
    final estimated = _nonNegativeInt(map, 'estimated_date_units');
    if (quantity == 0 ||
        orders == 0 ||
        orders > quantity ||
        estimated > quantity) {
      throw const FormatException('Invalid report row counts');
    }
    return SalesReportRow._(
      productId: productId,
      nameAr: _string(map, 'product_name_ar'),
      nameEn: _string(map, 'product_name_en'),
      color: _nullableString(map, 'selected_color'),
      size: _nullableString(map, 'selected_size'),
      quantity: quantity,
      orderCount: orders,
      estimatedDateUnits: estimated,
    );
  }

  final String? productId;
  final String nameAr;
  final String nameEn;
  final String? color;
  final String? size;
  final int quantity;
  final int orderCount;
  final int estimatedDateUnits;
}

/// A server-generated, delivered-only report; no customer or monetary fields.
class SalesReport {
  const SalesReport._({
    required this.storeNameAr,
    required this.generatedAt,
    required this.startDate,
    required this.endDate,
    required this.totalUnits,
    required this.totalOrders,
    required this.groupCount,
    required this.estimatedDateUnits,
    required this.rows,
  });

  factory SalesReport.fromMap(Map<String, dynamic> map) {
    if (map['store_name_ar'] != 'متجر ترمانيني' ||
        map['timezone'] != SalesReportDates.timezone ||
        map['basis'] != 'delivered_at' ||
        map['status'] != 'delivered') {
      throw const FormatException('Unsupported sales report metadata');
    }
    final start = _date(map, 'start_date');
    final end = _date(map, 'end_date');
    try {
      SalesReportRange(start: start, end: end);
    } on ArgumentError {
      throw const FormatException('Invalid report date range');
    }
    final generated = _string(map, 'generated_at');
    // A timestamp must declare its offset; never interpret server time in the
    // device timezone. Supabase can emit either Z or an explicit numeric offset.
    if (!RegExp(r'T.*(?:Z|[+-]\d{2}:?\d{2})$').hasMatch(generated)) {
      throw const FormatException('Report generated_at requires a timezone');
    }
    final generatedAt = DateTime.tryParse(generated);
    if (generatedAt == null) {
      throw const FormatException('Invalid report generated_at');
    }
    final rawRows = map['rows'];
    if (rawRows is! List) {
      throw const FormatException('Invalid report rows');
    }
    final rows = rawRows
        .map((row) {
          if (row is! Map) throw const FormatException('Invalid report row');
          return SalesReportRow.fromMap(Map<String, dynamic>.from(row));
        })
        .toList(growable: false);
    final units = _nonNegativeInt(map, 'total_units');
    final orders = _nonNegativeInt(map, 'total_orders');
    final groups = _nonNegativeInt(map, 'group_count');
    final estimated = _nonNegativeInt(map, 'estimated_date_units');
    final rowUnits = rows.fold<int>(0, (sum, row) => sum + row.quantity);
    final rowEstimated = rows.fold<int>(
      0,
      (sum, row) => sum + row.estimatedDateUnits,
    );
    final rowOrders = rows.fold<int>(0, (sum, row) => sum + row.orderCount);
    // A delivered order can span multiple groups, so total_orders is NOT the
    // sum of row.orderCount. Preserve the server's distinct-order total.
    if (groups != rows.length ||
        units != rowUnits ||
        estimated != rowEstimated ||
        estimated > units ||
        orders > units ||
        orders > rowOrders ||
        (units > 0 && orders == 0) ||
        rows.any((row) => row.orderCount > orders)) {
      throw const FormatException('Inconsistent sales report totals');
    }
    return SalesReport._(
      storeNameAr: _string(map, 'store_name_ar'),
      generatedAt: generatedAt.toUtc(),
      startDate: start,
      endDate: end,
      totalUnits: units,
      totalOrders: orders,
      groupCount: groups,
      estimatedDateUnits: estimated,
      rows: List<SalesReportRow>.unmodifiable(rows),
    );
  }

  final String storeNameAr;
  final DateTime generatedAt;
  final DateTime startDate;
  final DateTime endDate;
  final int totalUnits;
  final int totalOrders;
  final int groupCount;
  final int estimatedDateUnits;
  final List<SalesReportRow> rows;
  String get timezone => SalesReportDates.timezone;
  String get basis => 'delivered_at';
  String get status => 'delivered';
  bool get hasEstimatedDates => estimatedDateUnits > 0;
}

String _string(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String) throw FormatException('Invalid report $key');
  return value;
}

String? _nullableString(Map<String, dynamic> map, String key) {
  if (!map.containsKey(key)) throw FormatException('Missing report $key');
  final value = map[key];
  if (value != null && value is! String) {
    throw FormatException('Invalid report $key');
  }
  return value as String?;
}

int _nonNegativeInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < 0) {
    throw FormatException('Invalid report $key');
  }
  return value;
}

DateTime _date(Map<String, dynamic> map, String key) {
  final value = _string(map, key);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw FormatException('Invalid report $key');
  }
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (date == null ||
      date.year < 1 ||
      SalesReportDates.formatDate(date) != value) {
    throw FormatException('Invalid report $key');
  }
  return date;
}
