import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/sales_report.dart';

class SalesReportService {
  SalesReportService(this.db);

  final SupabaseClient db;

  Future<SalesReport> load({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final range = SalesReportRange(start: startDate, end: endDate);
    // This protected RPC is the authorization boundary. Never fall back to
    // client-side orders queries, local role flags, or fabricated report data.
    final payload = await db.rpc(
      'admin_sales_report',
      params: {
        'p_start_date': SalesReportDates.formatDate(range.start),
        'p_end_date': SalesReportDates.formatDate(range.end),
      },
    );
    if (payload is! Map) {
      throw const FormatException('Invalid sales report response');
    }
    final report = SalesReport.fromMap(Map<String, dynamic>.from(payload));
    if (report.startDate != range.start || report.endDate != range.end) {
      throw const FormatException('Sales report response period mismatch');
    }
    return report;
  }
}
