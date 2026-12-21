import 'package:ssb_runner/training/share_protocol/registry.g.dart';

Map<String, Object?> _asMap(Object? value) {
  return value is Map<String, Object?> ? value : const <String, Object?>{};
}

List<Object?> _asList(Object? value) {
  return value is List<Object?> ? value : const <Object?>[];
}

List<String> _strings(Object? value) {
  return _asList(value).whereType<String>().toList(growable: false);
}

/// Machine-readable metadata for one registered element or effect type.
class ShareProtocolTypeSpec {
  new(this.id);

  /// Type ID.
  final String id;

  /// Declared field keys.
  List<String> fields = const <String>[];

  /// Allowed child type IDs.
  List<String> allowedChildTypes = const <String>[];

  /// Maximum occurrences under the same parent.
  int maxPerParent = 1;

  /// Registered Dart handler name.
  String dartHandler = '';

  /// Registered JS handler name.
  String jsHandler = '';

  /// Behaviour mode required by the type, when restricted.
  String? requiredMode;

  /// Difficulty identity required by the type, when restricted.
  String? appliesToDifficultyId;
}

/// Machine-readable metadata for one registered field.
class ShareProtocolFieldSpec {
  new(this.owner, this.key);

  /// Owning type ID.
  final String owner;

  /// Field key inside the owner data object.
  final String key;

  /// `int`, `string`, `bool` or `object`.
  String type = '';

  /// `required`, `conditional` or `optional`.
  String presence = 'optional';

  /// Range expression from the registry (`0..q`, `1..3`, ...).
  String? range;

  /// Length expression or integer enum description.
  String? lengthSpec;

  /// Enum or regex guard description.
  String? enumSpec;

  /// Unknown/future value handling policy.
  String unknownValueHandling = 'invalid_field';

  /// Operations affected by this field.
  List<String> affectedOperations = const <String>[];
}

/// Typed view over the generated share protocol registry.
abstract final class ShareProtocolSchema {
  /// Registry version pinned by the generated mirror.
  static int get version => shareProtocolRegistryVersion;

  /// Registered element and effect types.
  static final Map<String, ShareProtocolTypeSpec> types = _loadTypes();

  /// Registered field specs keyed by `owner.key`.
  static final Map<String, ShareProtocolFieldSpec> fields = _loadFields();

  /// Selected protocol states from the registry.
  static final Map<String, Object?> states = _asMap(
    _asMap(shareProtocolRegistry['protocol'])['states'],
  );

  /// Behavior profile metadata.
  static final Map<String, Object?> behaviorProfiles = _asMap(
    shareProtocolRegistry['behaviorProfiles'],
  );

  /// Domain tables (contests, modes, accents, phonics, presets).
  static final Map<String, Object?> domain = _asMap(
    shareProtocolRegistry['domain'],
  );

  /// Registered resources (release resources, not test registrations).
  static List<Object?> get resources {
    final raw = shareProtocolRegistry['resources'];
    return raw is List<Object?> ? raw : const <Object?>[];
  }

  /// Difficulty behavior versions.
  static final Map<String, Object?> difficultyVersions = _asMap(
    _asMap(behaviorProfiles['difficulty'])['versions'],
  );

  /// Looks up a registered type spec.
  static ShareProtocolTypeSpec? type(String id) => types[id];

  /// Looks up a field spec, or null for an unknown field.
  static ShareProtocolFieldSpec? field(String owner, String key) {
    return fields['$owner.$key'];
  }

  /// Whether [id] is a registered type ID.
  static bool isKnownType(String id) => types.containsKey(id);

  static Map<String, ShareProtocolTypeSpec> _loadTypes() {
    final out = <String, ShareProtocolTypeSpec>{};
    for (final raw in _asList(shareProtocolRegistry['types'])) {
      final map = _asMap(raw);
      final id = map['id'];
      if (id is! String) continue;
      out[id] = _typeSpec(id, map);
    }
    return out;
  }

  static ShareProtocolTypeSpec _typeSpec(String id, Map<String, Object?> map) {
    final spec = ShareProtocolTypeSpec(id)
      ..fields = _strings(map['fields'])
      ..allowedChildTypes = _strings(map['allowedChildTypes']);
    _applyTypeMeta(spec, map);
    return spec;
  }

  static void _applyTypeMeta(
    ShareProtocolTypeSpec spec,
    Map<String, Object?> map,
  ) {
    final max = map['maxPerParent'];
    if (max is int) spec.maxPerParent = max;
    final handlers = _asMap(map['handlers']);
    spec
      ..dartHandler = _stringOr(handlers['dart'], '')
      ..jsHandler = _stringOr(handlers['js'], '');
    final requiredMode = map['requiredMode'];
    if (requiredMode is String) spec.requiredMode = requiredMode;
    final appliesTo = _asMap(map['appliesTo']);
    final dId = appliesTo['dId'];
    if (dId is String) spec.appliesToDifficultyId = dId;
  }

  static Map<String, ShareProtocolFieldSpec> _loadFields() {
    final out = <String, ShareProtocolFieldSpec>{};
    for (final raw in _asList(shareProtocolRegistry['fields'])) {
      final map = _asMap(raw);
      final owner = map['owner'];
      final key = map['key'];
      if (owner is! String || key is! String) continue;
      out['$owner.$key'] = _fieldSpec(owner, key, map);
    }
    return out;
  }

  static ShareProtocolFieldSpec _fieldSpec(
    String owner,
    String key,
    Map<String, Object?> map,
  ) {
    final spec = ShareProtocolFieldSpec(owner, key)
      ..type = _stringOr(map['type'], '')
      ..presence = _stringOr(map['presence'], 'optional')
      ..unknownValueHandling = _stringOr(
        map['unknownValueHandling'],
        'invalid_field',
      )
      ..affectedOperations = _strings(map['affectedOperations']);
    final range = map['range'];
    if (range is String) spec.range = range;
    final length = map['length'];
    if (length is String) spec.lengthSpec = length;
    final enumSpec = map['enum'];
    if (enumSpec is String) spec.enumSpec = enumSpec;
    return spec;
  }

  static String _stringOr(Object? value, String fallback) {
    return value is String ? value : fallback;
  }
}
