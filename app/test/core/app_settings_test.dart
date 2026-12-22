import 'package:flutter_test/flutter_test.dart';
import 'package:lvc_tarmani/core/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'legacy currency preference is ignored; locale restores safely',
    () async {
      SharedPreferences.setMockInitialValues({
        AppSettings.languageKey: 'en',
        'currency': 'USD',
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = AppSettings(prefs);
      expect(settings.locale.languageCode, 'en');
      expect(settings.isArabic, isFalse);
      expect(settings.tr('عربي', 'English'), 'English');
      expect(prefs.getString('currency'), 'USD');
      settings.dispose();
    },
  );

  test(
    'missing, invalid and wrongly typed language preferences use Arabic',
    () async {
      for (final values in <Map<String, Object>>[
        {},
        {AppSettings.languageKey: 'fr'},
        {AppSettings.languageKey: 42},
      ]) {
        SharedPreferences.setMockInitialValues(values);
        final settings = AppSettings(await SharedPreferences.getInstance());
        expect(settings.isArabic, isTrue);
        settings.dispose();
      }
    },
  );

  test(
    'language notifies before saving and rejects unsupported locales',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = AppSettings(prefs);
      var notifications = 0;
      settings.addListener(() => notifications++);
      final languageWrite = settings.setLanguage('en');
      expect(settings.locale.languageCode, 'en');
      expect(notifications, 1);
      await languageWrite;
      expect(prefs.getString(AppSettings.languageKey), 'en');
      expect(() => settings.setLanguage('fr'), throwsArgumentError);
      settings.dispose();
    },
  );

  test(
    'rapid language changes persist the final locale without races',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = AppSettings(prefs);
      await Future.wait([
        settings.setLanguage('en'),
        settings.setLanguage('ar'),
        settings.setLanguage('en'),
      ]);
      final restored = AppSettings(prefs);
      expect(restored.locale.languageCode, 'en');
      expect(restored.tr('عربي', 'English'), 'English');
      settings.dispose();
      restored.dispose();
    },
  );

  test(
    'listener-triggered language change persists the final locale',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = AppSettings(prefs);
      Future<void>? secondWrite;
      void listener() {
        if (!settings.isArabic) {
          settings.removeListener(listener);
          secondWrite = settings.setLanguage('ar');
        }
      }

      settings.addListener(listener);
      await settings.setLanguage('en');
      await secondWrite;
      expect(settings.isArabic, isTrue);
      expect(prefs.getString(AppSettings.languageKey), 'ar');
      settings.dispose();
    },
  );
}
