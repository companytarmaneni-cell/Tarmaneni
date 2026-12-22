import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppSettings extends ChangeNotifier {
  static const languageKey = 'language';
  static const publicCurrency = 'SYP';

  final SharedPreferences _preferences;
  late String _language;
  Future<void> _writes = Future<void>.value();

  AppSettings(this._preferences) {
    final language = _preferences.get(languageKey);
    _language = language == 'en' ? 'en' : 'ar';
  }

  Locale get locale => Locale(_language);
  bool get isArabic => _language == 'ar';

  String tr(String ar, String en) => isArabic ? ar : en;

  Future<void> setLanguage(String code) {
    final normalized = code.trim().toLowerCase();
    if (normalized != 'ar' && normalized != 'en') {
      throw ArgumentError('invalid_language');
    }
    final write = _persist(languageKey, normalized);
    if (_language != normalized) {
      _language = normalized;
      notifyListeners();
    }
    return write;
  }

  Future<void> _persist(String key, String value) {
    final write = _writes.then((_) async {
      if (!await _preferences.setString(key, value)) {
        throw StateError('persistence_failed');
      }
    });
    // Recover the queue, but still report this write's failure to its caller.
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
