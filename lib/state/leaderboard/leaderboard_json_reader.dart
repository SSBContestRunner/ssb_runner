import 'dart:convert';

/// Strict JSON readers for leaderboard response bodies.
///
/// Every helper rejects wrong types, floats where integers are required and
/// missing required fields with a [FormatException]; callers translate that
/// into a typed API failure so malformed server data never becomes state.
abstract final class LeaderboardJson {
  static Map<String, Object?> parseObject(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (error) {
      throw FormatException('response is not valid JSON: ${error.message}');
    }
    return map(decoded, 'response');
  }

  static Map<String, Object?> map(Object? value, String label) {
    if (value is Map<String, Object?>) {
      return value;
    }
    throw FormatException('$label must be a JSON object');
  }

  static List<Object?> list(Object? value, String label) {
    if (value is List<Object?>) {
      return value;
    }
    throw FormatException('$label must be a JSON array');
  }

  static String string(Object? value, String label) {
    if (value is String) {
      return value;
    }
    throw FormatException('$label must be a string');
  }

  static String nonEmptyString(Object? value, String label) {
    final text = string(value, label);
    if (text.isEmpty) {
      throw FormatException('$label must not be empty');
    }
    return text;
  }

  static String? optionalText(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null) {
      return null;
    }
    return nonEmptyString(value, key);
  }

  static int integer(Object? value, String label) {
    if (value is int) {
      return value;
    }
    throw FormatException('$label must be an integer');
  }

  static int? optionalInt(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null) {
      return null;
    }
    return integer(value, key);
  }

  static bool boolean(Object? value, String label) {
    if (value is bool) {
      return value;
    }
    throw FormatException('$label must be a boolean');
  }

  static double number(Object? value, String label) {
    if (value is num) {
      return value.toDouble();
    }
    throw FormatException('$label must be a number');
  }

  static double? optionalNumber(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null) {
      return null;
    }
    return number(value, key);
  }

  static Map<String, Object?>? optionalMap(
    Map<String, Object?> json,
    String key,
  ) {
    final value = json[key];
    if (value == null) {
      return null;
    }
    return map(value, key);
  }

  static List<Object?>? optionalList(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null) {
      return null;
    }
    return list(value, key);
  }

  static void rejectUnknown(
    Map<String, Object?> json,
    Set<String> allowed,
    String label,
  ) {
    for (final key in json.keys) {
      if (!allowed.contains(key)) {
        throw FormatException('$label has unknown field "$key"');
      }
    }
  }
}
