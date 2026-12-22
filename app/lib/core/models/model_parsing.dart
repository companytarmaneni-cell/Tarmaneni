/// Strict, dependency-free readers shared by persisted and database models.
abstract final class ModelParsing {
  static String string(Object? value, String field, {String? fallback}) {
    if (value == null && fallback != null) return fallback;
    if (value is! String) throw FormatException('Invalid $field');
    return value;
  }

  static String identifier(Object? value, String field) {
    final result = string(value, field).trim();
    if (result.isEmpty) throw FormatException('Invalid $field');
    return result;
  }

  static String? optionalString(Object? value, String field) {
    return value == null ? null : string(value, field);
  }

  static double number(Object? value, String field) {
    final number = value is num
        ? value.toDouble()
        : value is String
        ? double.tryParse(value.trim())
        : null;
    if (number == null || !number.isFinite) {
      throw FormatException('Invalid $field');
    }
    return number;
  }

  static double nonnegativeNumber(Object? value, String field) {
    final result = number(value, field);
    if (result < 0) throw FormatException('Invalid $field');
    return result;
  }

  static int integer(Object? value, String field, {int? fallback}) {
    if (value == null && fallback != null) return fallback;
    if (value is int) return value;
    final number = ModelParsing.number(value, field);
    if (number != number.truncateToDouble()) {
      throw FormatException('Invalid $field');
    }
    return number.toInt();
  }

  static int stock(Object? value) {
    final result = integer(value, 'stock_quantity', fallback: 0);
    if (result < 0) throw const FormatException('Invalid stock_quantity');
    return result;
  }

  static bool boolean(Object? value, String field, {bool fallback = true}) {
    if (value == null) return fallback;
    if (value is bool) return value;
    if (value == 1 || value == 'true') return true;
    if (value == 0 || value == 'false') return false;
    throw FormatException('Invalid $field');
  }

  static Map<String, dynamic> map(Object? value, String field) {
    if (value is! Map) throw FormatException('Invalid $field');
    try {
      return Map<String, dynamic>.from(value);
    } on TypeError {
      throw FormatException('Invalid $field');
    }
  }

  static List<dynamic> list(Object? value, String field) {
    if (value == null) return const [];
    if (value is! List) throw FormatException('Invalid $field');
    return value;
  }
}
