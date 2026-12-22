import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/app_config.dart';

void main() {
  String jwt(String role) =>
      'header.${base64Url.encode(utf8.encode(jsonEncode({'role': role}))).replaceAll('=', '')}.signature';

  test(
    'bundled Supabase configuration uses only public client credentials',
    () {
      expect(AppConfig.supabaseUrl, startsWith('https://'));
      expect(
        AppConfig.validate(
          AppConfig.supabaseUrl,
          AppConfig.supabasePublishableKey,
          true,
        ),
        isNull,
      );
    },
  );

  test('allows only public client credentials over HTTPS', () {
    expect(
      AppConfig.validate('https://store.supabase.co', jwt('anon'), true),
      isNull,
    );
    expect(
      AppConfig.validate(
        'https://store.supabase.co',
        'sb_publishable_1234567890abcdefghij',
        false,
      ),
      isNull,
    );
    expect(
      AppConfig.validate(
        'https://store.supabase.co',
        jwt('service_role'),
        true,
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        'https://store.supabase.co',
        'sb_secret_should_not_be_in_client',
        true,
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate('http://store.supabase.co', jwt('anon'), true),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        'https://user:pass@store.supabase.co',
        jwt('anon'),
        true,
      ),
      isNotNull,
    );
    expect(
      AppConfig.validate(
        'https://store.supabase.co?key=secret',
        jwt('anon'),
        true,
      ),
      isNotNull,
    );
    expect(AppConfig.validate('not-a-url', jwt('anon'), true), isNotNull);
  });
}
