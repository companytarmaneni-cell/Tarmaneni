import 'package:supabase_flutter/supabase_flutter.dart';

class MarketInsightsService {
  MarketInsightsService(this.db);

  final SupabaseClient db;

  Future<Map<String, dynamic>> load({
    required int days,
    required int activityOffset,
    int activityLimit = 40,
  }) async {
    final result = await db.rpc(
      'admin_market_insights',
      params: {
        'p_days': days,
        'p_activity_offset': activityOffset,
        'p_activity_limit': activityLimit,
      },
    );
    if (result is! Map) {
      throw const FormatException('invalid_market_insights_response');
    }
    return Map<String, dynamic>.from(result);
  }
}
