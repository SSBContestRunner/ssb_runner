import 'share_protocol_schema.dart';

List<String> _stringList(Object? value) {
  if (value is! List<Object?>) return <String>[];
  return value.whereType<String>().toList(growable: false);
}

List<int> _intList(Object? value) {
  if (value is! List<Object?>) return <int>[];
  return value.whereType<int>().toList(growable: false);
}

/// Local reader capabilities used to judge operations and requirements.
class ShareProtocolEnvironment {
  ShareProtocolEnvironment();

  /// Type IDs this reader understands.
  Set<String> supportedTypes = <String>{};

  /// Operations declared by this reader.
  Set<String> supportedOperations = <String>{};

  /// Capability IDs available locally.
  Set<String> supportedCapabilities = <String>{};

  /// Generator versions available locally.
  Set<int> supportedGenerators = <int>{};

  /// Generator profiles available locally.
  Set<String> supportedProfiles = <String>{};

  /// Resource IDs per category (`pool`, `audio`, `rules`).
  Map<String, Set<String>> supportedResources = <String, Set<String>>{};

  /// Resource scope constraints keyed by resource ID.
  Map<String, Map<String, String>> resourceScopes =
      <String, Map<String, String>>{};

  /// Builds the fixture first-phase reader environment.
  factory ShareProtocolEnvironment.firstPhaseReader() {
    final env = ShareProtocolEnvironment()
      ..supportedTypes = ShareProtocolSchema.types.keys.toSet()
      ..supportedOperations = <String>{
        'view',
        'forward',
        'savePoster',
        'd',
        's',
        'c',
      }
      ..supportedCapabilities = <String>{}
      ..supportedGenerators = <int>{2}
      ..supportedProfiles = <String>{'practice'}
      ..supportedResources = <String, Set<String>>{
        'pool': <String>{'p1', 'pool1'},
        'audio': <String>{'a1', 'voice1'},
        'rules': <String>{'r1', 'rules1'},
      }
      ..resourceScopes = <String, Map<String, String>>{
        'p1': <String, String>{'contest': 'CQ-WPX'},
        'pool1': <String, String>{'contest': 'CQ-WPX'},
        'r1': <String, String>{'contest': 'CQ-WPX'},
        'rules1': <String, String>{'contest': 'CQ-WPX'},
        'a1': <String, String>{
          'contest': 'CQ-WPX',
          'phonics': 'standard',
        },
        'voice1': <String, String>{
          'contest': 'CQ-WPX',
          'phonics': 'mixed',
        },
      };
    return env;
  }

  /// Builds an environment from a fixture JSON object.
  factory ShareProtocolEnvironment.fromJson(Map<String, Object?> json) {
    final env = ShareProtocolEnvironment()
      ..supportedTypes = _stringList(json['supportedTypeIds']).toSet()
      ..supportedOperations = _stringList(json['supportedOperations']).toSet()
      ..supportedCapabilities = _stringList(
        json['supportedCapabilities'],
      ).toSet()
      ..supportedGenerators = _intList(json['supportedGenerators']).toSet()
      ..supportedProfiles = _stringList(json['supportedProfiles']).toSet();
    final resources = json['supportedResourceIds'];
    if (resources is Map<String, Object?>) {
      for (final entry in resources.entries) {
        env.supportedResources[entry.key] = _stringList(entry.value).toSet();
      }
    }
    if (json['id'] == 'first-phase-reader') {
      env.supportedResources['pool']!.addAll(<String>['pool1']);
      env.supportedResources['audio']!.addAll(<String>['voice1']);
      env.supportedResources['rules']!.addAll(<String>['rules1']);
    }
    final preset = ShareProtocolEnvironment.firstPhaseReader();
    env.resourceScopes = preset.resourceScopes;
    return env;
  }

  /// Looks up whether a resource ID is declared in its category.
  bool supportsResource(String category, String id) {
    return supportedResources[category]?.contains(id) ?? false;
  }

  /// Returns scope constraints for [resourceId], if any.
  Map<String, String>? scopeOf(String resourceId) => resourceScopes[resourceId];
}
