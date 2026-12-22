import 'dart:convert';

class AppConfig {
  // Public client configuration. Never replace the publishable key with a secret/service_role key.
  static const supabaseUrl = 'https://jxgervxradvfpyqlykio.supabase.co';
  static const supabasePublishableKey =
      'sb_publishable_fE_ArfdsomPHl4UrCiBuKg_ZxYnJirD';
  static const callbackUrl = 'com.lvctarmani.app://login-callback/';

  static String? validate(String url, String key, bool ar) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return ar
          ? 'أدخل رابط مشروع HTTPS صحيحًا.'
          : 'Enter a valid HTTPS project URL.';
    }
    final value = key.trim();
    if (value.startsWith('sb_secret_')) {
      return ar
          ? 'لا تستخدم مفتاحًا سريًا أو service_role في التطبيق.'
          : 'Never use a secret or service_role key in the app.';
    }
    if (value.startsWith('sb_publishable_') && value.length > 24) return null;
    try {
      final parts = value.split('.');
      if (parts.length != 3) throw const FormatException('Invalid JWT');
      final body = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      if (body is Map && body['role'] == 'anon') return null;
    } catch (_) {
      // Only public client credentials are allowed. No secrets are logged.
    }
    return ar
        ? 'استخدم مفتاح anon أو sb_publishable من إعدادات المشروع.'
        : 'Use the project anon or sb_publishable key.';
  }
}
