import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_service.dart';

class StoreAboutSnapshot {
  const StoreAboutSnapshot({
    required this.profile,
    required this.locations,
    required this.links,
    required this.sections,
  });

  final Map<String, dynamic> profile;
  final List<Map<String, dynamic>> locations;
  final List<Map<String, dynamic>> links;
  final List<Map<String, dynamic>> sections;
}

class StoreAboutService {
  StoreAboutService(this.db) : _admin = AdminService(db);

  final SupabaseClient db;
  final AdminService _admin;

  static const platforms = <String>{
    'facebook',
    'instagram',
    'tiktok',
    'telegram',
    'youtube',
    'x',
    'snapchat',
    'whatsapp',
    'website',
    'other',
  };

  Future<StoreAboutSnapshot?> loadPublic() async {
    final rawProfile = await db
        .from('store_profile')
        .select(
          'store_name_ar,store_name_en,owner_name_ar,owner_name_en,'
          'description_ar,description_en,phone,whatsapp_phone,email,'
          'opening_hours_ar,opening_hours_en',
        )
        .eq('id', true)
        .eq('is_published', true)
        .maybeSingle();
    if (rawProfile == null) return null;

    final results = await Future.wait<List<dynamic>>([
      db
          .from('store_locations')
          .select(
            'id,label_ar,label_en,address_ar,address_en,phone,map_url,'
            'latitude,longitude,sort_order',
          )
          .eq('is_published', true)
          .order('sort_order')
          .order('id'),
      db
          .from('store_contact_links')
          .select('id,location_id,platform,label_ar,label_en,url,sort_order')
          .eq('is_published', true)
          .order('sort_order')
          .order('id'),
      db
          .from('store_about_sections')
          .select('id,title_ar,title_en,body_ar,body_en,sort_order')
          .eq('is_published', true)
          .order('sort_order')
          .order('id'),
    ]);
    return StoreAboutSnapshot(
      profile: Map<String, dynamic>.from(rawProfile),
      locations: _rows(results[0]),
      links: _rows(results[1]),
      sections: _rows(results[2]),
    );
  }

  Future<StoreAboutSnapshot> loadAdmin() async {
    await _requireAdmin();
    final rawProfile = await db
        .from('store_profile')
        .select(
          'store_name_ar,store_name_en,owner_name_ar,owner_name_en,'
          'description_ar,description_en,phone,whatsapp_phone,email,'
          'opening_hours_ar,opening_hours_en,is_published,updated_at',
        )
        .eq('id', true)
        .maybeSingle();
    if (rawProfile == null) throw StateError('store_profile_missing');

    final results = await Future.wait<List<dynamic>>([
      db
          .from('store_locations')
          .select(
            'id,label_ar,label_en,address_ar,address_en,phone,map_url,'
            'latitude,longitude,sort_order,is_published',
          )
          .order('sort_order')
          .order('id'),
      db
          .from('store_contact_links')
          .select(
            'id,location_id,platform,label_ar,label_en,url,sort_order,is_published',
          )
          .order('sort_order')
          .order('id'),
      db
          .from('store_about_sections')
          .select(
            'id,title_ar,title_en,body_ar,body_en,sort_order,is_published',
          )
          .order('sort_order')
          .order('id'),
    ]);
    return StoreAboutSnapshot(
      profile: Map<String, dynamic>.from(rawProfile),
      locations: _rows(results[0]),
      links: _rows(results[1]),
      sections: _rows(results[2]),
    );
  }

  Future<void> saveProfile(Map<String, dynamic> values) async {
    await _requireAdmin();
    const allowed = {
      'store_name_ar',
      'store_name_en',
      'owner_name_ar',
      'owner_name_en',
      'description_ar',
      'description_en',
      'phone',
      'whatsapp_phone',
      'email',
      'opening_hours_ar',
      'opening_hours_en',
      'is_published',
    };
    final payload = <String, dynamic>{};
    for (final entry in values.entries) {
      if (allowed.contains(entry.key)) payload[entry.key] = entry.value;
    }
    if (payload.isEmpty) throw ArgumentError('empty_profile_update');
    await db.from('store_profile').update(payload).eq('id', true);
  }

  Future<void> saveLocation({
    String? id,
    required Map<String, dynamic> values,
  }) async {
    await _requireAdmin();
    final payload = <String, dynamic>{
      'label_ar': _requiredText(values['label_ar']),
      'label_en': _optionalText(values['label_en']),
      'address_ar': _requiredText(values['address_ar']),
      'address_en': _optionalText(values['address_en']),
      'phone': _optionalText(values['phone']),
      'map_url': _optionalText(values['map_url']),
      'latitude': values['latitude'],
      'longitude': values['longitude'],
      'sort_order': values['sort_order'] ?? 0,
      'is_published': values['is_published'] == true,
    };
    if (id == null) {
      await db.from('store_locations').insert(payload);
    } else {
      await db.from('store_locations').update(payload).eq('id', id);
    }
  }

  Future<void> deleteLocation(String id) async {
    await _requireAdmin();
    await db.from('store_locations').delete().eq('id', id);
  }

  Future<void> saveLink({
    String? id,
    required Map<String, dynamic> values,
  }) async {
    await _requireAdmin();
    final platform = '${values['platform'] ?? ''}'.trim().toLowerCase();
    final url = _requiredText(values['url']);
    final uri = Uri.tryParse(url);
    if (!platforms.contains(platform) ||
        uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty) {
      throw ArgumentError('invalid_contact_link');
    }
    final locationId = _optionalText(values['location_id']);
    final payload = <String, dynamic>{
      'location_id': locationId,
      'platform': platform,
      'label_ar': _optionalText(values['label_ar']),
      'label_en': _optionalText(values['label_en']),
      'url': url,
      'sort_order': values['sort_order'] ?? 0,
      'is_published': values['is_published'] == true,
    };
    if (id == null) {
      await db.from('store_contact_links').insert(payload);
    } else {
      await db.from('store_contact_links').update(payload).eq('id', id);
    }
  }

  Future<void> deleteLink(String id) async {
    await _requireAdmin();
    await db.from('store_contact_links').delete().eq('id', id);
  }

  Future<void> saveSection({
    String? id,
    required Map<String, dynamic> values,
  }) async {
    await _requireAdmin();
    final payload = <String, dynamic>{
      'title_ar': _requiredText(values['title_ar']),
      'title_en': _optionalText(values['title_en']),
      'body_ar': _requiredText(values['body_ar']),
      'body_en': _optionalText(values['body_en']),
      'sort_order': values['sort_order'] ?? 0,
      'is_published': values['is_published'] == true,
    };
    if (id == null) {
      await db.from('store_about_sections').insert(payload);
    } else {
      await db.from('store_about_sections').update(payload).eq('id', id);
    }
  }

  Future<void> deleteSection(String id) async {
    await _requireAdmin();
    await db.from('store_about_sections').delete().eq('id', id);
  }

  Future<void> _requireAdmin() async {
    if (!await _admin.isAdmin()) throw StateError('forbidden');
  }

  static List<Map<String, dynamic>> _rows(List<dynamic> value) =>
      value.map((row) => Map<String, dynamic>.from(row as Map)).toList();

  static String _requiredText(Object? value) {
    final text = '$value'.trim();
    if (text.isEmpty || text == 'null') throw ArgumentError('required_text');
    return text;
  }

  static String? _optionalText(Object? value) {
    final text = '${value ?? ''}'.trim();
    return text.isEmpty ? null : text;
  }
}
