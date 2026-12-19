/// Strict typed accessors used by pack, manifest and payload validation.
Map<Object?, Object?> asJsonMap(Object? value, String label) {
  if (value is Map<Object?, Object?>) {
    return value;
  }
  throw FormatException('$label must be an object');
}

List<Object?> asJsonList(Object? value, String label) {
  if (value is List<Object?>) {
    return value;
  }
  throw FormatException('$label must be a list');
}

void requireExactKeys(
  Map<Object?, Object?> map,
  Set<String> expected,
  String label,
) {
  if (map.length != expected.length) {
    throw FormatException('$label must contain exactly ${expected.join(', ')}');
  }
  for (final key in map.keys) {
    if (key is! String || !expected.contains(key)) {
      throw FormatException('$label has an unknown field: $key');
    }
  }
}

int requireJsonInt(Object? value, String label) {
  if (value is int) {
    return value;
  }
  throw FormatException('$label must be an integer');
}

String requireJsonString(Object? value, String label) {
  if (value is String) {
    return value;
  }
  throw FormatException('$label must be a string');
}

String requireNonEmptyString(Object? value, String label) {
  final text = requireJsonString(value, label);
  if (text.isEmpty) {
    throw FormatException('$label must not be empty');
  }
  return text;
}

Map<String, Object?> requireStringKeyedMap(Object? value, String label) {
  final raw = asJsonMap(value, label);
  final result = <String, Object?>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      throw FormatException('$label keys must be strings');
    }
    result[key] = entry.value;
  }
  return result;
}

String checkPattern(String value, RegExp pattern, String label) {
  if (!pattern.hasMatch(value)) {
    throw FormatException('$label has an invalid format: $value');
  }
  return value;
}
