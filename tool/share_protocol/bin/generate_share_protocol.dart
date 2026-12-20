import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart'
    show PrefixRow, lookupCallsignPrefix, parsePrefixRows, readGeneratedDxccTsv;

const String _registryPath = 'protocol/share/registry.json';
const String _rulesSamplesPath = 'protocol/share/rules_samples.json';
const String _releaseId = 'protocol-1';
const String _releaseManifestPath = 'protocol/share/releases/protocol-1.json';
const String _releaseDependenciesPath =
    'protocol/share/releases/protocol-1-dependencies.json';
const String _generatedDartPath = 'lib/training/share_protocol/registry.g.dart';
const String _sharePublicDir = 'deploy/cloudflare/share/public';
const String _generatedJsPath = '$_sharePublicDir/protocol.generated.js';
const String _protocolManifestPath = '$_sharePublicDir/protocol-manifest.json';
const String _indexHtmlPath = '$_sharePublicDir/index.html';
const String _shareVectorsPath = 'test/fixtures/share_payload_vectors.json';

const List<String> _allowedContinents = <String>[
  'AF',
  'AS',
  'EU',
  'NA',
  'OC',
  'SA',
];

const List<String> _contestSourceFiles = <String>[
  'lib/contest_type/contest_definition.dart',
  'lib/contest_type/cq_and_arrl_definitions.dart',
  'lib/contest_type/iaru_and_jidx_definitions.dart',
];

void main(List<String> arguments) {
  final cli = _Cli.parse(arguments);
  if (cli.help) {
    _printUsage();
    return;
  }
  try {
    Directory.current = _resolveRepoRoot(cli.repoRoot);
    _run(cli);
  } on _Failure catch (error) {
    for (final message in error.messages) {
      stderr.writeln('error: $message');
    }
    exitCode = 1;
  } on FormatException catch (error) {
    stderr.writeln('error: ${error.message}');
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln('error: ${error.message} (${error.path})');
    exitCode = 1;
  }
}

String _resolveRepoRoot(String? explicit) {
  if (explicit != null) {
    final root = Directory(explicit).absolute;
    if (!_isRepoRoot(root)) {
      throw _Failure(<String>[
        '--repo-root is not an ssb_runner checkout: ${root.path}',
      ]);
    }
    return root.path;
  }
  var directory = Directory.current.absolute;
  while (true) {
    if (_isRepoRoot(directory)) {
      return directory.path;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw const _Failure(<String>[
        'could not locate the ssb_runner repository root from the current directory; pass --repo-root=<path>',
      ]);
    }
    directory = parent;
  }
}

bool _isRepoRoot(Directory directory) {
  final pubspec = File(p.join(directory.path, 'pubspec.yaml'));
  if (!pubspec.existsSync()) {
    return false;
  }
  return RegExp(
    r'^name:\s*ssb_runner\s*$',
    multiLine: true,
  ).hasMatch(pubspec.readAsStringSync());
}

void _printUsage() {
  stdout
    ..writeln(
      'Usage: dart run tool/share_protocol/bin/generate_share_protocol.dart [options]',
    )
    ..writeln()
    ..writeln('Options:')
    ..writeln(
      '  --check                 Verify outputs and fixtures without writing',
    )
    ..writeln(
      '  --base-ref <git-ref>    Compare against registry/fixtures at a base ref',
    )
    ..writeln(
      '  --describe-resources    Print current resource entries for registration',
    )
    ..writeln(
      '  --repo-root <path>      Repository root (defaults to nearest ssb_runner checkout)',
    )
    ..writeln('  --help                  Show this help');
}

void _run(_Cli cli) {
  final registryFile = File(_registryPath);
  final registryBytes = registryFile.readAsBytesSync();
  final registry = _asMap(
    jsonDecode(utf8.decode(registryBytes)),
    _registryPath,
  );
  final rulesSamples = _readJsonMap(_rulesSamplesPath);
  final domain = _extractDomain();
  final resources = _computeResources(registry, domain, rulesSamples);

  if (cli.describeResources) {
    final entries = _suggestedResourceEntries(resources);
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(entries));
    return;
  }

  final failures = <String>[];
  _validateRegistry(registry, domain, resources, failures);
  _validateFixtures(registry, domain, rulesSamples, failures);
  if (failures.isNotEmpty) {
    throw _Failure(failures);
  }

  final voiceMeta = resources.voiceMeta;
  final publicData = _buildPublicData(registry, domain, resources, voiceMeta);
  final generatedDart = _formatDart(_buildGeneratedDart(publicData));
  final generatedJs = _buildGeneratedJs(publicData);
  final protocolManifest = _buildProtocolManifest(
    registry,
    generatedJs,
    failures,
  );
  final release = _buildReleaseFiles(
    registry,
    registryBytes,
    resources,
    domain,
  );

  final outputs = <String, String>{
    _generatedDartPath: generatedDart,
    _generatedJsPath: generatedJs,
    _protocolManifestPath: protocolManifest,
    _releaseManifestPath: release.manifest,
    _releaseDependenciesPath: release.dependencies,
  };

  if (cli.check) {
    for (final entry in outputs.entries) {
      final file = File(entry.key);
      if (!file.existsSync()) {
        failures.add('missing generated file: ${entry.key}');
        continue;
      }
      final actual = file.readAsStringSync();
      if (actual != entry.value) {
        failures.add('generated file drift: ${entry.key}');
      }
    }
    if (cli.baseRef != null) {
      _validateBaseRef(cli.baseRef!, registry, resources, failures);
    }
    if (failures.isNotEmpty) {
      throw _Failure(failures);
    }
    stdout.writeln(
      'share protocol check passed: ${outputs.length} generated files and '
      '${resources.drafts.length} resources match',
    );
    return;
  }

  if (cli.baseRef != null) {
    _validateBaseRef(cli.baseRef!, registry, resources, failures);
    if (failures.isNotEmpty) {
      throw _Failure(failures);
    }
  }
  for (final entry in outputs.entries) {
    _writeText(entry.key, entry.value);
  }
  stdout.writeln(
    'wrote ${outputs.length} generated files and verified '
    '${resources.drafts.length} resources',
  );
}

final class _Cli {
  const new({
    required this.check,
    required this.describeResources,
    required this.help,
    this.baseRef,
    this.repoRoot,
  });

  factory parse(List<String> arguments) {
    var check = false;
    var describe = false;
    var help = false;
    String? baseRef;
    String? repoRoot;
    for (var index = 0; index < arguments.length; index++) {
      final argument = arguments[index];
      switch (argument) {
        case '--check':
          check = true;
        case '--describe-resources':
          describe = true;
        case '--help' || '-h':
          help = true;
        case '--base-ref':
          if (index + 1 >= arguments.length) {
            throw const _Failure(<String>['--base-ref requires a value']);
          }
          index += 1;
          baseRef = arguments[index];
        case '--repo-root':
          if (index + 1 >= arguments.length) {
            throw const _Failure(<String>['--repo-root requires a value']);
          }
          index += 1;
          repoRoot = arguments[index];
        default:
          if (argument.startsWith('--repo-root=')) {
            final value = argument.substring('--repo-root='.length);
            if (value.isEmpty) {
              throw const _Failure(<String>['--repo-root requires a value']);
            }
            repoRoot = value;
          } else {
            throw _Failure(<String>['unknown argument: $argument']);
          }
      }
    }
    return _Cli(
      check: check,
      describeResources: describe,
      help: help,
      baseRef: baseRef,
      repoRoot: repoRoot,
    );
  }

  final bool check;
  final bool describeResources;
  final bool help;
  final String? baseRef;
  final String? repoRoot;
}

final class _Failure implements Exception {
  const new(this.messages);

  final List<String> messages;
}

final class _ResourceDraft {
  new({
    required this.category,
    required this.scope,
    required this.implementation,
    required this.status,
  });

  final String category;
  final Map<String, String> scope;
  final Map<String, String> implementation;
  final Map<String, bool> status;
  final Map<String, String> dependencyHashes = <String, String>{};

  late final String digest = _sha256Text(
    dependencyHashes.keys
        .toList(growable: false)
        .sortedUtf8()
        .map((path) => '$path\t${dependencyHashes[path]}\n')
        .join(),
  );

  String get scopeTsv => _keyValueTsv(scope, requireAsciiKeys: true);

  void addDep(String path, List<int> bytes) {
    _validateDependencyPath(path);
    final previous = dependencyHashes[path];
    if (previous != null) {
      throw _Failure(<String>['duplicate dependency path: $path']);
    }
    dependencyHashes[path] = _sha256Bytes(bytes);
  }

  void addTextDep(String path, String text) => addDep(path, utf8.encode(text));

  void addKnownHash(String path, String hash) {
    _validateDependencyPath(path);
    if (dependencyHashes.containsKey(path)) {
      throw _Failure(<String>['duplicate dependency path: $path']);
    }
    dependencyHashes[path] = hash;
  }

  Map<String, Object?> toRegistryEntry(String id) => <String, Object?>{
    'id': id,
    'category': category,
    'scope': _sortedMap(scope),
    'implementation': _sortedMap(implementation),
    'digest': digest,
    'status': _sortedMap(status.cast<String, Object?>()),
  };
}

final class _ComputedResources {
  const new({
    required this.drafts,
    required this.voiceMeta,
    required this.excludedPoolCount,
    required this.poolRowCount,
  });

  final List<_ResourceDraft> drafts;
  final Map<String, Object?> voiceMeta;
  final int excludedPoolCount;
  final int poolRowCount;
}

final class _DomainData {
  const new({
    required this.contests,
    required this.legacyContestAliases,
    required this.modes,
    required this.accents,
    required this.phonics,
    required this.difficulty,
    required this.dxccAccents,
    required this.myAudioAccentDir,
    required this.defaultAccentDir,
  });

  final List<String> contests;
  final Map<String, String> legacyContestAliases;
  final List<String> modes;
  final List<Map<String, Object?>> accents;
  final List<String> phonics;
  final Map<String, Object?> difficulty;
  final Map<int, String> dxccAccents;
  final String myAudioAccentDir;
  final String defaultAccentDir;

  Map<String, Object?> toJson() => <String, Object?>{
    'contests': contests,
    'legacyContestAliases': _sortedMap(legacyContestAliases),
    'modes': modes,
    'accents': accents,
    'phonics': phonics,
    'difficulty': difficulty,
    'dxccAccents': _sortedMap(<String, Object?>{
      for (final entry in dxccAccents.entries) '${entry.key}': entry.value,
    }),
    'myAudioAccentDir': myAudioAccentDir,
    'defaultAccentDir': defaultAccentDir,
  };
}

final class _Token {
  const new(this.kind, this.text, {this.intValue = 0});
  final String kind;
  final String text;
  final int intValue;
}

final class _Call {
  const new(this.name, this.positional, this.named);
  final String name;
  final List<Object?> positional;
  final Map<String, Object?> named;
}

final class _ExprParser {
  new(this.tokens);
  final List<_Token> tokens;
  int index = 0;

  Object? parseExpression() {
    final token = tokens[index];
    if (token.kind == 'int') {
      index += 1;
      return token.intValue;
    }
    if (token.kind == 'string') {
      index += 1;
      return token.text;
    }
    if (token.kind == 'ident') {
      index += 1;
      if (index < tokens.length && tokens[index].text == '(') {
        return _parseCall(token.text);
      }
      if (token.text == 'true') return true;
      if (token.text == 'false') return false;
      return _Identifier(token.text);
    }
    throw FormatException('unexpected token in Dart expression: ${token.text}');
  }

  _Call _parseCall(String name) {
    _expect('(');
    final positional = <Object?>[];
    final named = <String, Object?>{};
    while (tokens[index].text != ')') {
      if (tokens[index].kind == 'ident' &&
          index + 1 < tokens.length &&
          tokens[index + 1].text == ':') {
        final key = tokens[index].text;
        index += 2;
        named[key] = parseExpression();
      } else {
        positional.add(parseExpression());
      }
      if (tokens[index].text == ',') {
        index += 1;
      } else if (tokens[index].text != ')') {
        throw FormatException('expected , or ) after argument in $name');
      }
    }
    _expect(')');
    return _Call(name, positional, named);
  }

  void _expect(String text) {
    if (index >= tokens.length || tokens[index].text != text) {
      throw FormatException('expected $text in Dart expression');
    }
    index += 1;
  }
}

final class _Identifier {
  const new(this.name);
  final String name;
}

final class _ReleaseFiles {
  const new({required this.manifest, required this.dependencies});
  final String manifest;
  final String dependencies;
}

Map<String, Object?> _readJsonMap(String path) {
  final text = File(path).readAsStringSync();
  return _asMap(jsonDecode(text), path);
}

Map<String, Object?> _asMap(Object? value, String context) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) {
    return value.map((key, item) => MapEntry('$key', item));
  }
  throw FormatException('$context: expected JSON object');
}

List<Object?> _asList(Object? value, String context) {
  if (value is List) return value;
  throw FormatException('$context: expected JSON array');
}

String _asString(Object? value, String context) {
  if (value is String) return value;
  throw FormatException('$context: expected string');
}

int _asInt(Object? value, String context) {
  if (value is int) return value;
  throw FormatException('$context: expected integer');
}

bool _asBool(Object? value, String context) {
  if (value is bool) return value;
  throw FormatException('$context: expected boolean');
}

Map<String, String> _asStringMap(Object? value, String context) {
  final map = _asMap(value, context);
  final result = <String, String>{};
  for (final entry in map.entries) {
    result[entry.key] = _asString(entry.value, '$context.${entry.key}');
  }
  return result;
}

Map<String, Object?> _sortedMap(Map<String, Object?>? input) {
  if (input == null) return <String, Object?>{};
  final keys = input.keys.toList(growable: false)..sortedUtf8();
  final result = <String, Object?>{};
  for (final key in keys) {
    final value = input[key];
    result[key] = value is Map<String, Object?> ? _sortedMap(value) : value;
  }
  return result;
}

Object? _sortJsonValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.map((key) => '$key').toList(growable: false)
      ..sortedUtf8();
    return <String, Object?>{
      for (final key in keys) key: _sortJsonValue(value[key]),
    };
  }
  if (value is List) {
    return value.map(_sortJsonValue).toList(growable: false);
  }
  return value;
}

String _canonicalJson(Object? value) {
  final sorted = _sortJsonValue(value);
  return '${const JsonEncoder.withIndent('  ').convert(sorted)}\n';
}

String _sha256Bytes(List<int> bytes) => crypto.sha256.convert(bytes).toString();

String _sha256Text(String value) => _sha256Bytes(utf8.encode(value));

void _writeText(String path, String content) {
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content, flush: true);
}

String _keyValueTsv(
  Map<String, String> values, {
  required bool requireAsciiKeys,
}) {
  final keys = values.keys.toList(growable: false)..sortedUtf8();
  final buffer = StringBuffer();
  for (final key in keys) {
    if (requireAsciiKeys && !_isAscii(key)) {
      throw _Failure(<String>['scope key must be ASCII: $key']);
    }
    final value = values[key]!;
    if (key.contains('\t') ||
        key.contains('\n') ||
        value.contains('\t') ||
        value.contains('\n')) {
      throw _Failure(<String>['invalid TSV scope entry: $key']);
    }
    buffer
      ..write(key)
      ..write('\t')
      ..write(value)
      ..write('\n');
  }
  return buffer.toString();
}

const String _backslash = '\u005c';

bool _isAscii(String value) => value.codeUnits.every((unit) => unit <= 0x7f);

void _validateDependencyPath(String path) {
  if (path.isEmpty ||
      path.startsWith('/') ||
      path.contains(_backslash) ||
      path.contains('\t') ||
      path.contains('\n') ||
      path.contains('\r')) {
    throw _Failure(<String>['invalid dependency path: $path']);
  }
  final segments = path.split('/');
  for (final segment in segments) {
    if (segment.isEmpty || segment == '.' || segment == '..') {
      throw _Failure(<String>['invalid dependency path segment: $path']);
    }
  }
}

extension _SortedStrings on List<String> {
  List<String> sortedUtf8() {
    sort((left, right) {
      final a = utf8.encode(left);
      final b = utf8.encode(right);
      final length = a.length < b.length ? a.length : b.length;
      for (var index = 0; index < length; index++) {
        final diff = a[index] - b[index];
        if (diff != 0) return diff;
      }
      return a.length - b.length;
    });
    return this;
  }
}

_DomainData _extractDomain() {
  final contestSource = _contestSourceFiles
      .map((path) => File(path).readAsStringSync())
      .join('\n');
  final definitionSource = File(_contestSourceFiles.first).readAsStringSync();
  final allMatch = RegExp(
    r'static const all = <ContestDefinition>\[(.*?)\];',
    dotAll: true,
  ).firstMatch(definitionSource);
  if (allMatch == null) {
    throw const FormatException('ContestRegistry.all not found');
  }
  final classNames = RegExp(r'(\w+)\(\)')
      .allMatches(allMatch.group(1)!)
      .map((match) => match.group(1)!)
      .toList();
  final contests = <String>[];
  for (final className in classNames) {
    final match = RegExp(
      "class $className\\b[\\s\\S]*?String get id => '([^']+)';",
    ).firstMatch(contestSource);
    if (match == null) {
      throw FormatException('contest id not found for $className');
    }
    contests.add(match.group(1)!);
  }
  if (contests.isEmpty) {
    throw const FormatException('ContestRegistry.all is empty');
  }

  final legacyAliases = <String, String>{};
  final aliasMatch = RegExp(
    r'static const legacyAliases = <String, String>\{(.*?)\};',
    dotAll: true,
  ).firstMatch(definitionSource);
  if (aliasMatch != null) {
    for (final match in RegExp(
      r"'([^']+)'\s*:\s*'([^']+)'",
    ).allMatches(aliasMatch.group(1)!)) {
      legacyAliases[match.group(1)!] = match.group(2)!;
    }
  }

  final profileSource = File('lib/training/training_profile.dart')
      .readAsStringSync();
  final modeBlock = _enumBlock(profileSource, 'TrainingMode');
  final modes = RegExp(
    r"^\s*\w+\(\s*'([^']+)'",
    multiLine: true,
  ).allMatches(modeBlock).map((match) => match.group(1)!).toList();
  if (modes.isEmpty) {
    throw const FormatException('TrainingMode values not found');
  }

  final accentSource = File('lib/audio/accent_policy.dart').readAsStringSync();
  final accentBlock = _enumBlock(accentSource, 'IncomingAccent');
  final accents = <Map<String, Object?>>[];
  for (final match in RegExp(
    r"(\w+)\('([^']+)',\s*'[^']*',\s*(?:'([^']+)'|(null))\)",
  ).allMatches(accentBlock)) {
    accents.add(<String, Object?>{
      'id': match.group(2),
      'assetDir': match.group(3),
    });
  }
  if (accents.isEmpty) {
    throw const FormatException('IncomingAccent values not found');
  }
  final myAudioAccentDir =
      RegExp(r"myAudioAccentDir\s*=\s*'([^']+)'")
          .firstMatch(accentSource)
          ?.group(1) ??
      'Global';
  final dxccAccents = <int, String>{};
  final dxccBlockMatch = RegExp(
    r'_dxccAccents = <int, String>\{(.*?)\};',
    dotAll: true,
  ).firstMatch(accentSource);
  if (dxccBlockMatch == null) {
    throw const FormatException('_dxccAccents map not found');
  }
  for (final match in RegExp(
    r"(\d+):\s*'([A-Z]+)'",
  ).allMatches(dxccBlockMatch.group(1)!)) {
    dxccAccents[int.parse(match.group(1)!)] = match.group(2)!;
  }
  if (dxccAccents.isEmpty) {
    throw const FormatException('_dxccAccents map is empty');
  }

  final audioLoaderSource = File('lib/audio/audio_loader.dart')
      .readAsStringSync();
  final phonicBlock = _enumBlock(audioLoaderSource, 'PhonicType');
  final phonics = phonicBlock
      .split(',')
      .map((entry) => entry.trim())
      .where((entry) => entry.isNotEmpty)
      .toList();
  if (phonics.isEmpty) {
    throw const FormatException('PhonicType values not found');
  }

  final difficulty = _extractDifficultyDomain();
  return _DomainData(
    contests: contests,
    legacyContestAliases: legacyAliases,
    modes: modes,
    accents: accents,
    phonics: phonics,
    difficulty: difficulty,
    dxccAccents: dxccAccents,
    myAudioAccentDir: myAudioAccentDir,
    defaultAccentDir: 'US',
  );
}

String _enumBlock(String source, String name) {
  final match = RegExp('enum $name\\s*\\{([\\s\\S]*?)\\}').firstMatch(source);
  if (match == null) {
    throw FormatException('enum $name not found');
  }
  return match.group(1)!;
}

Map<String, Object?> _extractDifficultyDomain() {
  final source = File('lib/training/difficulty/difficulty_presets.dart')
      .readAsStringSync();
  final customId = RegExp("customId = '([^']+)'").firstMatch(source)?.group(1);
  final defaultId = RegExp("defaultId = '([^']+)'")
      .firstMatch(source)
      ?.group(1);
  final baselineMatch = RegExp(r'baselineVersion = (\d+)').firstMatch(source);
  if (customId == null || defaultId == null || baselineMatch == null) {
    throw const FormatException('DifficultyPresetRegistry metadata not found');
  }
  final baselineVersion = int.parse(baselineMatch.group(1)!);
  final idsMatch = RegExp(r'officialIds = \[(.*?)\]').firstMatch(source);
  if (idsMatch == null) {
    throw const FormatException('officialIds not found');
  }
  final officialIds = RegExp('[a-z]+')
      .allMatches(idsMatch.group(1)!)
      .map((match) => match.group(0)!)
      .toList();

  final configCalls = <String, _Call>{};
  for (final match in RegExp(
    r'static const DifficultyConfig (\w+) = DifficultyConfig\(',
  ).allMatches(source)) {
    final open = source.indexOf('(', match.start + match.group(0)!.length - 1);
    final close = _findClosing(source, open);
    final expression = 'DifficultyConfig${source.substring(open, close + 1)}';
    final parser = _ExprParser(_tokenizeDart(expression));
    final call = parser.parseExpression();
    if (call is! _Call || call.name != 'DifficultyConfig') {
      throw FormatException('invalid preset config ${match.group(1)}');
    }
    configCalls[match.group(1)!] = call;
  }

  final allMatch = RegExp(
    r'static const List<DifficultyPreset> all = \[(.*?)\];',
    dotAll: true,
  ).firstMatch(source);
  if (allMatch == null) {
    throw const FormatException('DifficultyPresetRegistry.all not found');
  }
  final presets = <Map<String, Object?>>[];
  for (final match in RegExp(
    r"DifficultyPreset\(\s*id:\s*'([^']+)'\s*,\s*version:\s*(\w+)\s*,\s*config:\s*(\w+)\s*,?\s*\)",
    dotAll: true,
  ).allMatches(allMatch.group(1)!)) {
    final id = match.group(1)!;
    final versionToken = match.group(2)!;
    final version = versionToken == 'baselineVersion'
        ? baselineVersion
        : int.parse(versionToken);
    final call = configCalls[match.group(3)!];
    if (call == null) {
      throw FormatException('config not found for preset $id');
    }
    final config = _evaluateDifficultyConfig(call);
    if (config['src'] != id) {
      throw FormatException('preset $id sourcePresetId mismatch');
    }
    presets.add(<String, Object?>{'id': id, 'version': version, ...config});
  }
  if (presets.length != officialIds.length) {
    throw const FormatException('DifficultyPresetRegistry.all incomplete');
  }
  return <String, Object?>{
    'customId': customId,
    'defaultId': defaultId,
    'baselineVersion': baselineVersion,
    'officialIds': officialIds,
    'presets': presets,
  };
}

int _findClosing(String source, int openIndex) {
  var depth = 0;
  var inString = false;
  for (var index = openIndex; index < source.length; index++) {
    final char = source[index];
    if (inString) {
      if (char == _backslash) {
        index += 1;
      } else if (char == "'") {
        inString = false;
      }
      continue;
    }
    if (char == "'") {
      inString = true;
    } else if (char == '(') {
      depth += 1;
    } else if (char == ')') {
      depth -= 1;
      if (depth == 0) return index;
    }
  }
  throw const FormatException('unbalanced parentheses');
}

List<_Token> _tokenizeDart(String source) {
  final tokens = <_Token>[];
  var index = 0;
  while (index < source.length) {
    final char = source[index];
    if (char.trim().isEmpty) {
      index += 1;
      continue;
    }
    if (char == '/' && index + 1 < source.length) {
      final next = source[index + 1];
      if (next == '/') {
        final newline = source.indexOf('\n', index);
        index = newline == -1 ? source.length : newline + 1;
        continue;
      }
      if (next == '*') {
        final close = source.indexOf('*/', index + 2);
        if (close == -1) throw const FormatException('unterminated comment');
        index = close + 2;
        continue;
      }
    }
    if (char == "'") {
      final buffer = StringBuffer();
      index += 1;
      while (index < source.length && source[index] != "'") {
        if (source[index] == _backslash && index + 1 < source.length) {
          buffer.write(source[index + 1]);
          index += 2;
        } else {
          buffer.write(source[index]);
          index += 1;
        }
      }
      index += 1;
      tokens.add(_Token('string', buffer.toString()));
      continue;
    }
    if (char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57) {
      var end = index;
      while (end < source.length) {
        final unit = source.codeUnitAt(end);
        if (unit < 48 || unit > 57) break;
        end += 1;
      }
      final text = source.substring(index, end);
      tokens.add(_Token('int', text, intValue: int.parse(text)));
      index = end;
      continue;
    }
    final identMatch = RegExp(
      r'[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*',
    ).matchAsPrefix(source, index);
    if (identMatch != null) {
      tokens.add(_Token('ident', identMatch.group(0)!));
      index = identMatch.end;
      continue;
    }
    if ('(),:[]'.contains(char)) {
      tokens.add(_Token('punct', char));
      index += 1;
      continue;
    }
    throw FormatException('unexpected character in Dart expression: $char');
  }
  return tokens;
}

Map<String, Object?> _evaluateDifficultyConfig(_Call call) {
  final named = call.named;
  final sourceId = named['sourcePresetId'];
  if (sourceId is! String) {
    throw const FormatException('DifficultyConfig.sourcePresetId missing');
  }
  final incoming = _evalIncoming(named['incoming']);
  final environment = _evalEnvironment(named['environment']);
  final pileup = _evalPileup(named['pileup']);
  return <String, Object?>{
    'src': sourceId,
    'speed': incoming['speedPercent'],
    'snr': incoming['targetSnrDb'],
    'comp': incoming['compression'],
    'hiss': incoming['receiverHiss'],
    'clip': incoming['inSignalNoise'],
    'hints': incoming['stageHints'],
    'qsb': incoming['qsb'],
    'off': incoming['carrierOffset'],
    'var': incoming['signalVariation'],
    'qrn': environment['qrn'],
    'beat': environment['beatWhistle'],
    'cw': environment['cw'],
    'rtty': environment['rtty'],
    'speech': environment['offsetSpeech'],
    'adj': environment['station'],
    'leak': environment['leak'],
    'spl': environment['splatter'],
    'stations': pileup['stations'],
    'overlap': pileup['overlap'],
    'letters': pileup['letterGapMs'],
    'floor': pileup['weakestSnrDb'],
    'vol': pileup['volume'],
    'spd': pileup['speed'],
    'tone': pileup['timbre'],
    'freq': pileup['frequency'],
  };
}

Map<String, Object?> _evalIncoming(Object? node) {
  final call = _expectCall(node, 'DifficultyIncoming');
  final voice = _expectCall(call.named['voice'], 'DifficultyVoice');
  final noise = _expectCall(call.named['noise'], 'DifficultyNoise');
  final signal = _expectCall(call.named['signal'], 'DifficultySignal');
  return <String, Object?>{
    'speedPercent': voice.named['speedPercent'],
    'compression': _evalTier(voice.named['compression']),
    'targetSnrDb': noise.named['targetSnrDb'],
    'receiverHiss': noise.named['receiverHiss'],
    'inSignalNoise': noise.named['inSignalNoise'],
    'qsb': _evalEffect(signal.named['qsb']),
    'carrierOffset': _evalEffect(signal.named['carrierOffset']),
    'signalVariation': _evalEffect(signal.named['signalVariation']),
    'stageHints': call.named['stageHints'],
  };
}

Map<String, Object?> _evalEnvironment(Object? node) {
  final call = _expectCall(node, 'DifficultyEnvironment');
  final qrm = _expectCall(call.named['qrm'], 'DifficultyQrm');
  final adjacent = _expectCall(call.named['adjacent'], 'DifficultyAdjacent');
  return <String, Object?>{
    'qrn': _evalEffect(call.named['qrn']),
    'beatWhistle': _evalEffect(qrm.named['beatWhistle']),
    'cw': _evalEffect(qrm.named['cw']),
    'rtty': _evalEffect(qrm.named['rtty']),
    'offsetSpeech': _evalEffect(qrm.named['offsetSpeech']),
    'station': _evalEffect(adjacent.named['station']),
    'leak': _evalEffect(adjacent.named['leak']),
    'splatter': _evalEffect(adjacent.named['splatter']),
  };
}

Map<String, Object?> _evalPileup(Object? node) {
  final call = _expectCall(node, 'DifficultyPileup');
  final layout = _expectCall(call.named['layout'], 'DifficultyPileupLayout');
  final separation = _expectCall(
    call.named['separation'],
    'DifficultySeparation',
  );
  return <String, Object?>{
    'stations': layout.named['stations'],
    'overlap': _evalOverlap(layout.named['overlap']),
    'letterGapMs': layout.named['letterGapMs'],
    'weakestSnrDb': layout.named['weakestSnrDb'],
    'volume': _evalEffect(separation.named['volume']),
    'speed': _evalEffect(separation.named['speed']),
    'timbre': _evalEffect(separation.named['timbre']),
    'frequency': _evalEffect(separation.named['frequency']),
  };
}

_Call _expectCall(Object? node, String name) {
  if (node is _Call && node.name == name) return node;
  throw FormatException('expected $name constructor call');
}

int _evalTier(Object? node) {
  if (node is _Identifier) {
    const codes = <String, int>{
      'DifficultyTier.weak': 1,
      'DifficultyTier.medium': 2,
      'DifficultyTier.strong': 3,
    };
    final code = codes[node.name];
    if (code != null) return code;
  }
  throw FormatException('invalid DifficultyTier: $node');
}

int _evalOverlap(Object? node) {
  if (node is _Identifier) {
    const codes = <String, int>{
      'PileupOverlap.low': 1,
      'PileupOverlap.medium': 2,
      'PileupOverlap.high': 3,
    };
    final code = codes[node.name];
    if (code != null) return code;
  }
  throw FormatException('invalid PileupOverlap: $node');
}

int _evalEffect(Object? node) {
  if (node is! _Call || !node.name.startsWith('DifficultyEffect.')) {
    throw FormatException('expected DifficultyEffect call, got $node');
  }
  final kind = node.name.substring('DifficultyEffect.'.length);
  if (kind == 'off') {
    if (node.positional.isNotEmpty || node.named.isNotEmpty) {
      throw const FormatException('DifficultyEffect.off takes no arguments');
    }
    return 0;
  }
  if (kind == 'on') {
    if (node.named.isNotEmpty || node.positional.length > 1) {
      throw const FormatException('DifficultyEffect.on arguments invalid');
    }
    if (node.positional.isEmpty) return 1;
    return _evalTier(node.positional.first);
  }
  throw FormatException('unknown DifficultyEffect variant: $kind');
}

_ComputedResources _computeResources(
  Map<String, Object?> registry,
  _DomainData domain,
  Map<String, Object?> rulesSamples,
) {
  final profiles = _asMap(registry['behaviorProfiles'], 'behaviorProfiles');
  final poolProfile = _asMap(profiles['pool'], 'behaviorProfiles.pool');
  final audioProfile = _asMap(profiles['audio'], 'behaviorProfiles.audio');
  final rulesProfile = _asMap(profiles['rules'], 'behaviorProfiles.rules');
  final sourceInputs = _asMap(registry['sourceInputs'], 'sourceInputs');
  final callsignsBytes = File('assets/callsign/callsigns.txt')
      .readAsBytesSync();
  final actualCallsignsSha = _sha256Bytes(callsignsBytes);
  final expectedCallsignsSha = _asString(
    sourceInputs['callsignsSha256'],
    'sourceInputs.callsignsSha256',
  );
  if (actualCallsignsSha != expectedCallsignsSha) {
    throw _Failure(<String>[
      'assets/callsign/callsigns.txt changed: $actualCallsignsSha (registry sourceInputs has $expectedCallsignsSha)',
    ]);
  }
  final dxccTsv = readGeneratedDxccTsv(Directory.current.path);
  final dxccHeader = RegExp(
    r'^#dxcc-tsv v(\d+)',
    multiLine: true,
  ).firstMatch(dxccTsv);
  final expectedDxccVersion = _asInt(
    sourceInputs['dxccBundledDataVersion'],
    'sourceInputs.dxccBundledDataVersion',
  );
  if (dxccHeader == null ||
      int.parse(dxccHeader.group(1)!) != expectedDxccVersion) {
    throw _Failure(<String>[
      'bundled DXCC data version does not match registry sourceInputs ($expectedDxccVersion)',
    ]);
  }

  final tree = _voiceTree();
  final voiceMeta = _voiceMetadataFromTree(tree, domain);
  final pool = _buildPool(callsignsBytes);
  final poolTsv = pool.rows.map((row) => row.toTsv()).join();
  final exchangeByContest = _asStringMap(
    poolProfile['exchangeByContest'],
    'behaviorProfiles.pool.exchangeByContest',
  );
  final poolBehavior = _asString(
    poolProfile['behavior'],
    'behaviorProfiles.pool.behavior',
  );
  final prefixLookup = _asString(
    poolProfile['prefixLookup'],
    'behaviorProfiles.pool.prefixLookup',
  );
  final phonicsAlgorithm = _asString(
    audioProfile['phonicsAlgorithm'],
    'behaviorProfiles.audio.phonicsAlgorithm',
  );
  final status = <String, bool>{'readable': true, 'executable': true};
  final drafts = <_ResourceDraft>[];

  for (final contest in domain.contests) {
    final exchange = exchangeByContest[contest];
    if (exchange == null) {
      throw FormatException('missing exchange behavior for $contest');
    }
    final scope = <String, String>{
      'behavior': poolBehavior,
      'contest': contest,
      'exchange': exchange,
      'prefix_lookup': prefixLookup,
    };
    final draft =
        _ResourceDraft(
            category: 'pool',
            scope: scope,
            implementation: <String, String>{
              'behavior': poolBehavior,
              'exchange': exchange,
              'prefix_lookup': prefixLookup,
            },
            status: status,
          )
          ..addTextDep(
            'meta/scope.tsv',
            _keyValueTsv(scope, requireAsciiKeys: true),
          )
          ..addTextDep('pool/behavior.txt', '$poolBehavior\n')
          ..addTextDep('pool/callers.tsv', poolTsv)
          ..addTextDep('pool/exchange.txt', '$exchange\n')
          ..addTextDep('pool/prefix.txt', '$prefixLookup\n');
    drafts.add(draft);
  }

  final voiceHashes = <String, String>{};
  String voiceHash(String relativePath) {
    return voiceHashes.putIfAbsent(relativePath, () {
      return _sha256Bytes(File('assets/$relativePath').readAsBytesSync());
    });
  }

  final accentDirsById = <String, String>{};
  for (final accent in domain.accents) {
    final id = accent['id']! as String;
    final assetDir = accent['assetDir'] as String?;
    if (assetDir != null) {
      accentDirsById[id] = assetDir;
      if (!tree.containsKey(assetDir)) {
        throw _Failure(<String>['missing voice asset directory: $assetDir']);
      }
    }
  }
  final autoDirs = <String>{};
  final accentLines = StringBuffer();
  for (final row in pool.rows) {
    final dir = domain.dxccAccents[row.dxccId] ?? domain.defaultAccentDir;
    autoDirs.add(dir);
    accentLines
      ..write(row.call)
      ..write('\t')
      ..write(dir)
      ..write('\n');
  }
  final autoAccents = accentLines.toString();
  for (final dir in autoDirs) {
    if (!tree.containsKey(dir)) {
      throw _Failure(<String>['accent mapping references missing dir: $dir']);
    }
  }

  for (final contest in domain.contests) {
    for (final accent in domain.accents) {
      final accentId = accent['id']! as String;
      final fixedDir = accentDirsById[accentId];
      for (final phonics in domain.phonics) {
        final selectedDirs = accentId == 'auto'
            ? (autoDirs.toList(growable: false)..sortedUtf8())
            : <String>[fixedDir!];
        final scope = <String, String>{
          'accent': accentId,
          'accent_dirs': selectedDirs.join(','),
          'contest': contest,
          'phonics': phonics,
          'phonics_algorithm': phonicsAlgorithm,
        };
        final draft =
            _ResourceDraft(
                category: 'audio',
                scope: scope,
                implementation: <String, String>{
                  'phonicsAlgorithm': phonicsAlgorithm,
                },
                status: status,
              )
              ..addTextDep(
                'meta/scope.tsv',
                _keyValueTsv(scope, requireAsciiKeys: true),
              )
              ..addTextDep('audio/behavior.txt', '$phonicsAlgorithm\n');
        if (accentId == 'auto') {
          draft.addTextDep('audio/accents.tsv', autoAccents);
        }
        final dirs = <String>[domain.myAudioAccentDir, ...selectedDirs];
        final subdirs = _audioSubdirs(phonics);
        final voicePaths = <String>[];
        for (final dir in dirs) {
          for (final subdir in subdirs) {
            final files = tree[dir]?[subdir];
            if (files != null) voicePaths.addAll(files);
          }
        }
        voicePaths.sort(_compareUtf8);
        for (final path in voicePaths) {
          draft.addKnownHash(path, voiceHash(path));
        }
        drafts.add(draft);
      }
    }
  }

  final contestsSamples = _asMap(
    rulesSamples['contests'],
    'rules_samples.contests',
  );
  final shared = rulesSamples['shared'];
  for (final contest in domain.contests) {
    final profile = _asMap(rulesProfile[contest], 'rules.$contest');
    final implementation = <String, String>{};
    for (final key in <String>[
      'rules',
      'scoring',
      'duration',
      'ending',
      'penalty',
      'dedup',
    ]) {
      implementation[key] = _asString(profile[key], 'rules.$contest.$key');
    }
    final scope = <String, String>{
      'contest': contest,
      'duration': implementation['duration']!,
      'ending': implementation['ending']!,
      'rules': implementation['rules']!,
    };
    final samplePayload = <String, Object?>{
      'contest': contest,
      'shared': shared,
      'samples': contestsSamples[contest],
    };
    final draft =
        _ResourceDraft(
            category: 'rules',
            scope: scope,
            implementation: implementation,
            status: status,
          )
          ..addTextDep(
            'meta/scope.tsv',
            _keyValueTsv(scope, requireAsciiKeys: true),
          )
          ..addTextDep(
            'rules/behavior.tsv',
            _keyValueTsv(implementation, requireAsciiKeys: true),
          )
          ..addTextDep('rules/samples.json', _canonicalJson(samplePayload));
    drafts.add(draft);
  }
  return _ComputedResources(
    drafts: drafts,
    voiceMeta: voiceMeta,
    excludedPoolCount: pool.excluded,
    poolRowCount: pool.rows.length,
  );
}

List<String> _audioSubdirs(String phonics) {
  final common = <String>['Common', 'Number'];
  switch (phonics) {
    case 'standard':
      return <String>['ICAO', ...common];
    case 'location':
      return <String>['Location', ...common];
    case 'mixed':
      return <String>['Alphabet', 'ICAO', 'Location', ...common];
    default:
      throw _Failure(<String>['unknown phonics value: $phonics']);
  }
}

final class _Pool {
  const new({required this.rows, required this.excluded});
  final List<_PoolRow> rows;
  final int excluded;
}

final class _PoolRow {
  const new({
    required this.call,
    required this.dxccId,
    required this.continent,
    required this.cq,
    required this.itu,
  });

  final String call;
  final int dxccId;
  final String continent;
  final int? cq;
  final int? itu;

  String toTsv() => '$call\t$dxccId\t$continent\t${cq ?? '-'}\t${itu ?? '-'}\n';
}

_Pool _buildPool(List<int> callsignBytes) {
  final prefixRows = <String, PrefixRow>{
    for (final row in parsePrefixRows(
      readGeneratedDxccTsv(Directory.current.path),
    ))
      row.call: row,
  };
  final lines = const LineSplitter().convert(utf8.decode(callsignBytes));
  final seen = <String>{};
  final rows = <_PoolRow>[];
  var excluded = 0;
  for (final line in lines) {
    final normalized = line.trim().toUpperCase();
    if (normalized.isEmpty || !seen.add(normalized)) continue;
    final row = lookupCallsignPrefix(prefixRows, normalized);
    if (row == null || !_allowedContinents.contains(row.continent)) {
      excluded += 1;
      continue;
    }
    rows.add(
      _PoolRow(
        call: normalized,
        dxccId: row.dxccId,
        continent: row.continent,
        cq: row.cqz,
        itu: row.ituz,
      ),
    );
  }
  if (rows.isEmpty) {
    throw const _Failure(<String>['callsign pool has no usable rows']);
  }
  return _Pool(rows: rows, excluded: excluded);
}

Map<String, Map<String, List<String>>> _voiceTree() {
  final root = Directory('assets/voice');
  if (!root.existsSync()) {
    throw const _Failure(<String>[
      'missing assets/voice; initialize the assets submodule first',
    ]);
  }
  final tree = <String, Map<String, List<String>>>{};
  final dirs = root.listSync().whereType<Directory>().toList()
    ..sort((a, b) => _compareUtf8(_basename(a.path), _basename(b.path)));
  for (final dir in dirs) {
    final dirName = _basename(dir.path);
    if (dirName.startsWith('.')) continue;
    final subMap = <String, List<String>>{};
    final subdirs = dir.listSync().whereType<Directory>().toList()
      ..sort((a, b) => _compareUtf8(_basename(a.path), _basename(b.path)));
    for (final subdir in subdirs) {
      final subName = _basename(subdir.path);
      if (subName.startsWith('.')) continue;
      final names =
          subdir
              .listSync()
              .whereType<File>()
              .map((file) => _basename(file.path))
              .where((name) => !name.startsWith('.'))
              .toList(growable: false)
            ..sort(_compareUtf8);
      if (names.isEmpty) continue;
      subMap[subName] = <String>[
        for (final name in names) 'voice/$dirName/$subName/$name',
      ];
    }
    if (subMap.isNotEmpty) tree[dirName] = subMap;
  }
  if (tree.isEmpty) {
    throw const _Failure(<String>['assets/voice has no voice directories']);
  }
  return tree;
}

Map<String, Object?> _voiceMetadataFromTree(
  Map<String, Map<String, List<String>>> tree,
  _DomainData domain,
) {
  final dirs =
      tree.keys
          .where((dir) => dir != domain.myAudioAccentDir)
          .toList(growable: false)
        ..sortedUtf8();
  final alphabet = <String, Object?>{};
  final fileCounts = <String, Object?>{};
  for (final dir in tree.keys.toList(growable: false)..sortedUtf8()) {
    var count = 0;
    for (final files in tree[dir]!.values) {
      count += files.length;
    }
    fileCounts[dir] = count;
  }
  for (final dir in dirs) {
    final files = tree[dir]!['Alphabet'] ?? const <String>[];
    final letters =
        files
            .map((path) => _basename(path).replaceAll(RegExp(r'\.mp3$'), ''))
            .toList(growable: false)
          ..sortedUtf8();
    alphabet[dir] = letters;
  }
  return <String, Object?>{
    'sharedDir': domain.myAudioAccentDir,
    'accentDirs': dirs,
    'alphabetByAccent': alphabet,
    'fileCountByAccent': fileCounts,
  };
}

String _basename(String path) {
  final index = path.lastIndexOf(Platform.pathSeparator);
  return index == -1 ? path : path.substring(index + 1);
}

int _compareUtf8(String left, String right) {
  final a = utf8.encode(left);
  final b = utf8.encode(right);
  final length = a.length < b.length ? a.length : b.length;
  for (var index = 0; index < length; index++) {
    final diff = a[index] - b[index];
    if (diff != 0) return diff;
  }
  return a.length - b.length;
}

List<Map<String, Object?>> _suggestedResourceEntries(
  _ComputedResources resources,
) {
  final counters = <String, int>{'pool': 0, 'audio': 0, 'rules': 0};
  final prefixes = <String, String>{'pool': 'p', 'audio': 'a', 'rules': 'r'};
  final entries = <Map<String, Object?>>[];
  for (final draft in resources.drafts) {
    final next = counters[draft.category]! + 1;
    counters[draft.category] = next;
    entries.add(draft.toRegistryEntry('${prefixes[draft.category]}$next'));
  }
  entries.sort((a, b) => _compareUtf8('${a['id']}', '${b['id']}'));
  return entries;
}

void _validateRegistry(
  Map<String, Object?> registry,
  _DomainData domain,
  _ComputedResources resources,
  List<String> failures,
) {
  if (registry['schema'] != 'ssb-share-protocol-registry') {
    failures.add('registry.schema must be ssb-share-protocol-registry');
  }
  if (registry['registryVersion'] is! int) {
    failures.add('registry.registryVersion must be an integer');
  }
  final protocol = _asMap(registry['protocol'], 'protocol');
  for (final key in <String>[
    'format',
    'encoding',
    'identifierRules',
    'valueRules',
    'limits',
    'states',
    'reasonCodes',
    'operationRequirementRules',
    'displayAndPrivacy',
    'resourceCategories',
    'reproduction',
  ]) {
    if (!protocol.containsKey(key)) failures.add('protocol.$key is missing');
  }
  final types = _asList(registry['types'], 'types');
  final fieldList = _asList(registry['fields'], 'fields');
  final operations = _asList(registry['operations'], 'operations');
  final capabilities = _asList(registry['capabilities'], 'capabilities');
  final registryResources = _asList(registry['resources'], 'resources');
  final legacy = _asMap(registry['legacy'], 'legacy');
  final profiles = _asMap(registry['behaviorProfiles'], 'behaviorProfiles');

  final typeIds = <String>{};
  final typeKeys = <String, Map<String, Object?>>{};
  final childEdges = <String, List<String>>{};
  for (final raw in types) {
    final type = _asMap(raw, 'types[]');
    final id = _asString(type['id'], 'type.id');
    final parent = _asString(type['parentPath'], 'type.parentPath');
    final key = '$parent|$id';
    if (!RegExp(r'^[a-z][a-z0-9._-]{0,31}$').hasMatch(id)) {
      failures.add('invalid type id: $id');
    }
    if (!RegExp(r'^0\.\.\d+$')
        .hasMatch(_asString(type['cardinality'], '$id.cardinality'))) {
      failures.add('invalid cardinality for type $id');
    }
    if (typeIds.contains(id)) {
      failures.add('duplicate type id: $id');
    }
    typeIds.add(id);
    typeKeys[key] = type;
    final handlers = _asMap(type['handlers'], '$id.handlers');
    if (_asString(handlers['dart'], '$id.handlers.dart').isEmpty ||
        _asString(handlers['js'], '$id.handlers.js').isEmpty) {
      failures.add('type $id handlers must be non-empty');
    }
    final allowed = _asList(type['allowedChildTypes'], '$id.allowedChildTypes')
        .map((item) => _asString(item, '$id.allowedChildTypes[]'))
        .toList(growable: false);
    childEdges[id] = allowed;
    if (type['status'] != 'registered') {
      failures.add('type $id must have registered status');
    }
  }
  for (final type in typeKeys.values) {
    final id = type['id']! as String;
    final parent = _asString(type['parentPath'], '$id.parentPath');
    final allowed = childEdges[id]!;
    for (final child in allowed) {
      final childType = typeKeys['/e/*/e|$child'];
      if (childType == null) {
        failures.add('type $id allows unregistered child type $child');
      } else if (childType['parentPath'] != '/e/*/e') {
        failures.add('effect $child must use parentPath /e/*/e');
      }
    }
    if (parent != '/e') {
      var listed = false;
      for (final other in typeKeys.values) {
        final otherId = other['id']! as String;
        if (childEdges[otherId]!.contains(id)) listed = true;
      }
      if (!listed) {
        failures.add('type $id is not allowed by any parent type');
      }
    }
  }
  final visiting = <String>{};
  final visited = <String>{};
  bool hasCycle(String node) {
    if (visited.contains(node)) return false;
    if (!visiting.add(node)) return true;
    for (final child in childEdges[node] ?? const <String>[]) {
      if (hasCycle(child)) return true;
    }
    visiting.remove(node);
    visited.add(node);
    return false;
  }

  for (final id in typeIds) {
    if (hasCycle(id)) {
      failures.add('cycle in type hierarchy at $id');
      break;
    }
  }

  final fieldsByKey = <String, Map<String, Object?>>{};
  for (final raw in fieldList) {
    final field = _asMap(raw, 'fields[]');
    final owner = _asString(field['owner'], 'field.owner');
    final key = _asString(field['key'], 'field.key');
    final fullKey = '$owner.$key';
    if (fieldsByKey.containsKey(fullKey)) {
      failures.add('duplicate field entry: $fullKey');
    }
    fieldsByKey[fullKey] = field;
    if (owner != 'root' && owner != 'element' && !typeIds.contains(owner)) {
      failures.add('field $fullKey has unknown owner');
    }
    final presence = _asString(field['presence'], '$fullKey.presence');
    if (!<String>{'required', 'optional', 'conditional'}.contains(presence)) {
      failures.add('field $fullKey has invalid presence $presence');
    }
    for (final keyName in <String>[
      'type',
      'unknownValueHandling',
      'privacy',
      'affectedOperations',
    ]) {
      if (!field.containsKey(keyName)) {
        failures.add('field $fullKey missing $keyName');
      }
    }
    final affected = _asList(
      field['affectedOperations'],
      '$fullKey.affectedOperations',
    ).map((item) => '$item').toList(growable: false);
    for (final operation in affected) {
      if (!<String>{
        'view',
        'forward',
        'savePoster',
        'd',
        's',
        'c',
      }.contains(operation)) {
        failures.add('field $fullKey affects unknown operation $operation');
      }
    }
    if (owner != 'root' && owner != 'element') {
      final type = typeKeys.values.firstWhere(
        (candidate) => candidate['id'] == owner,
        orElse: () => <String, Object?>{},
      );
      final declared =
          (type['fields'] as List?)
              ?.map((item) => '$item')
              .toList(growable: false) ??
          const <String>[];
      if (!declared.contains(key)) {
        failures.add('type $owner does not list field $key');
      }
    }
  }

  final operationIds = <String>{};
  final operationMap = <String, Map<String, Object?>>{};
  for (final raw in operations) {
    final operation = _asMap(raw, 'operations[]');
    final id = _asString(operation['id'], 'operation.id');
    if (!operationIds.add(id)) {
      failures.add('duplicate operation: $id');
    }
    operationMap[id] = operation;
  }
  for (final entry in operationMap.entries) {
    final id = entry.key;
    final operation = entry.value;
    final inherits = _asList(
      operation['inherits'],
      '$id.inherits',
    ).map((item) => '$item').toList(growable: false);
    for (final parent in inherits) {
      if (!operationIds.contains(parent)) {
        failures.add('operation $id inherits unknown operation $parent');
      }
    }
    for (final keyName in <String>[
      'requiredInputs',
      'blockedBy',
      'applicableWhen',
    ]) {
      if (operation[keyName] == null) {
        failures.add('operation $id missing $keyName');
      }
    }
  }
  final opVisit = <String>{};
  final opDone = <String>{};
  bool opCycle(String id) {
    if (opDone.contains(id)) return false;
    if (!opVisit.add(id)) return true;
    final inherits =
        (operationMap[id]?['inherits'] as List?)?.map((item) => '$item') ??
        const <String>[];
    for (final parent in inherits) {
      if (operationMap.containsKey(parent) && opCycle(parent)) return true;
    }
    opVisit.remove(id);
    opDone.add(id);
    return false;
  }

  for (final id in operationIds) {
    if (opCycle(id)) {
      failures.add('cycle in operation inheritance at $id');
      break;
    }
  }

  final capabilityIds = <String>{};
  for (final raw in capabilities) {
    final capability = _asMap(raw, 'capabilities[]');
    final id = _asString(capability['id'], 'capability.id');
    if (!RegExp(r'^[a-z][a-z0-9._-]{0,47}$').hasMatch(id)) {
      failures.add('invalid capability id: $id');
    }
    if (!capabilityIds.add(id)) {
      failures.add('duplicate capability id: $id');
    }
    for (final keyName in <String>[
      'operations',
      'trigger',
      'location',
      'handler',
      'positiveSample',
      'negativeSample',
    ]) {
      if (capability[keyName] == null) {
        failures.add('capability $id missing $keyName');
      }
    }
    final ops = _asList(
      capability['operations'],
      '$id.operations',
    ).map((item) => '$item').toList(growable: false);
    for (final op in ops) {
      if (!<String>{'d', 's', 'c'}.contains(op)) {
        failures.add('capability $id declares invalid operation $op');
      }
    }
  }

  _validateResourceEntries(registryResources, resources, failures);

  _validateBehaviorProfiles(registry, domain, profiles, failures);
  _validateFieldAlignment(registry, domain, fieldsByKey, failures);
  final executionAllowlist = legacy['executionAllowlist'];
  if (executionAllowlist is! List || executionAllowlist.isNotEmpty) {
    failures.add('legacy.executionAllowlist must be an empty array');
  }
  final formats = _asList(legacy['formats'], 'legacy.formats');
  for (final format in formats) {
    final map = _asMap(format, 'legacy.formats[]');
    if (_asString(map['format'], 'legacy.format').isEmpty ||
        map['readable'] != true ||
        map['executable'] != false) {
      failures.add('legacy format must stay readable and non-executable');
    }
  }
}

void _validateResourceEntries(
  List<Object?> registryResources,
  _ComputedResources computed,
  List<String> failures,
) {
  final draftBySignature = <String, _ResourceDraft>{};
  for (final draft in computed.drafts) {
    final signature = _resourceSignature(
      draft.category,
      draft.scope,
      draft.implementation,
      draft.digest,
    );
    if (draftBySignature.containsKey(signature)) {
      failures.add('computed resource duplicate: ${draft.category}');
    }
    draftBySignature[signature] = draft;
  }
  final ids = <String>{};
  final numbersByCategory = <String, List<int>>{};
  final digestsByCategory = <String, Set<String>>{};
  final matched = <String>{};
  final prefixes = <String, String>{'pool': 'p', 'audio': 'a', 'rules': 'r'};
  for (final raw in registryResources) {
    final entry = _asMap(raw, 'resources[]');
    final id = _asString(entry['id'], 'resource.id');
    final category = _asString(entry['category'], 'resource.category');
    final prefix = prefixes[category];
    if (prefix == null) {
      failures.add('resource $id has unknown category $category');
      continue;
    }
    if (!ids.add(id)) failures.add('duplicate resource id: $id');
    final match = RegExp('^$prefix(\\d+)\$').firstMatch(id);
    if (match == null) {
      failures.add('resource id $id does not match category $category');
      continue;
    }
    final number = int.parse(match.group(1)!);
    if (number < 1) failures.add('resource id $id must be positive');
    numbersByCategory.putIfAbsent(category, () => <int>[]).add(number);
    final scope = _asStringMap(entry['scope'], '$id.scope');
    final implementation = _asStringMap(
      entry['implementation'],
      '$id.implementation',
    );
    final digest = _asString(entry['digest'], '$id.digest');
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      failures.add('resource $id digest is not lowercase sha256');
    }
    final status = _asMap(entry['status'], '$id.status');
    if (!_asBool(status['readable'], '$id.status.readable')) {
      failures.add('resource $id must be readable');
    }
    if (status['executable'] is! bool) {
      failures.add('resource $id executable status must be boolean');
    }
    final seenDigests = digestsByCategory.putIfAbsent(
      category,
      () => <String>{},
    );
    if (!seenDigests.add(digest)) {
      failures.add('resource $id reuses a digest in category $category');
    }
    final signature = _resourceSignature(
      category,
      scope,
      implementation,
      digest,
    );
    final draft = draftBySignature[signature];
    if (draft == null) {
      failures.add(
        'registered resource $id does not match current computed resources '
        '(digest $digest)',
      );
    } else {
      matched.add(signature);
    }
  }
  for (final entry in draftBySignature.entries) {
    if (!matched.contains(entry.key)) {
      final draft = entry.value;
      failures.add(
        'computed resource not registered: ${draft.category} '
        '${_canonicalJson(draft.scope).trim()} digest ${draft.digest}',
      );
    }
  }
  for (final entry in numbersByCategory.entries) {
    final numbers = entry.value.toList(growable: false)..sort();
    for (var index = 0; index < numbers.length; index++) {
      if (numbers[index] != index + 1) {
        failures.add(
          'resource ids for ${entry.key} must be contiguous from 1; '
          'got $numbers',
        );
      }
    }
  }
}

String _resourceSignature(
  String category,
  Map<String, String> scope,
  Map<String, String> implementation,
  String digest,
) {
  return '$category\u0000${_canonicalJson(scope)}'
      '${_canonicalJson(implementation)}$digest';
}

void _validateBehaviorProfiles(
  Map<String, Object?> registry,
  _DomainData domain,
  Map<String, Object?> profiles,
  List<String> failures,
) {
  final pool = _asMap(profiles['pool'], 'behaviorProfiles.pool');
  final exchange = _asStringMap(
    pool['exchangeByContest'],
    'behaviorProfiles.pool.exchangeByContest',
  );
  if (exchange.keys.toSet().length != domain.contests.length ||
      !domain.contests.every(exchange.containsKey)) {
    failures.add('pool exchange behavior map must cover all contests');
  }
  _requireOutputFiles(
    _asList(
      pool['sourceDependencies'],
      'pool.sourceDependencies',
    ).map((item) => '$item').toList(growable: false),
    'pool.sourceDependencies',
    failures,
  );
  final audio = _asMap(profiles['audio'], 'behaviorProfiles.audio');
  if (audio['phonicsAlgorithm'] != 'ph1') {
    failures.add('audio.phonicsAlgorithm must be ph1');
  }
  _requireOutputFiles(
    _asList(
      audio['sourceDependencies'],
      'audio.sourceDependencies',
    ).map((item) => '$item').toList(growable: false),
    'audio.sourceDependencies',
    failures,
  );
  final rules = _asMap(profiles['rules'], 'behaviorProfiles.rules');
  if (rules.keys.toSet().length != domain.contests.length ||
      !domain.contests.every(rules.containsKey)) {
    failures.add('rules behavior map must cover all contests');
  }
  for (final contest in domain.contests) {
    if (!rules.containsKey(contest)) continue;
    final entry = _asMap(rules[contest], 'behaviorProfiles.rules.$contest');
    for (final key in <String>[
      'rules',
      'scoring',
      'duration',
      'ending',
      'penalty',
      'dedup',
    ]) {
      if (_asString(entry[key], '$contest.$key').isEmpty) {
        failures.add('rules $contest has empty $key');
      }
    }
    _requireOutputFiles(
      _asList(
        entry['sourceDependencies'],
        '$contest.sourceDependencies',
      ).map((item) => '$item').toList(growable: false),
      'rules.$contest.sourceDependencies',
      failures,
    );
  }
  final difficulty = _asMap(
    profiles['difficulty'],
    'behaviorProfiles.difficulty',
  );
  final versions = _asMap(difficulty['versions'], 'difficulty.versions');
  final expectedVersions = _difficultyVersionsFromSource();
  const versionKeys = <String, String>{
    'schema': 'schema',
    'map': 'mapping',
    'dsp': 'dsp',
    'rngOfficial': 'legacyRandomStreams',
    'rngCustom': 'randomStreams',
    'bed': 'bedAlgorithm',
    'time': 'timingAlgorithm',
  };
  for (final entry in versionKeys.entries) {
    if (versions[entry.key] != expectedVersions[entry.value]) {
      failures.add(
        'difficulty.versions.${entry.key} does not match '
        'DifficultyVersions.${entry.value}',
      );
    }
  }
  _requireOutputFiles(
    _asList(
      difficulty['sourceDependencies'],
      'difficulty.sourceDependencies',
    ).map((item) => '$item').toList(growable: false),
    'difficulty.sourceDependencies',
    failures,
  );
  final generation = _asMap(
    profiles['generation'],
    'behaviorProfiles.generation',
  );
  final practice2 = _asMap(generation['practice2'], 'generation.practice2');
  final reproduction = _asMap(
    _asMap(registry['protocol'], 'protocol')['reproduction'],
    'protocol.reproduction',
  );
  if (practice2['generator'] != reproduction['generator'] ||
      practice2['profile'] != reproduction['profile'] ||
      practice2['phonicAlgorithm'] != reproduction['phonicAlgorithm'] ||
      practice2['fingerprintAlgorithm'] !=
          reproduction['fingerprintAlgorithm']) {
    failures.add('generation.practice2 must match protocol.reproduction');
  }
}

Map<String, int> _difficultyVersionsFromSource() {
  final source = File('lib/training/difficulty/difficulty_versions.dart')
      .readAsStringSync();
  final values = <String, int>{};
  for (final match in RegExp(
    r'static const int (\w+) = (\d+);',
  ).allMatches(source)) {
    values[match.group(1)!] = int.parse(match.group(2)!);
  }
  return values;
}

void _requireOutputFiles(
  List<String> paths,
  String label,
  List<String> failures,
) {
  if (paths.isEmpty) {
    failures.add('$label must not be empty');
    return;
  }
  for (final path in paths) {
    if (!File(path).existsSync()) {
      failures.add('$label references missing file: $path');
    }
  }
}

void _validateFieldAlignment(
  Map<String, Object?> registry,
  _DomainData domain,
  Map<String, Map<String, Object?>> fieldsByKey,
  List<String> failures,
) {
  List<String>? enumOf(String key) {
    final raw = fieldsByKey[key]?['enum'];
    if (raw is List) {
      return raw.map((item) => '$item').toList(growable: false);
    }
    return null;
  }

  void expectEnum(String key, List<String> expected) {
    final actual = enumOf(key);
    if (actual == null || !_sameStringList(actual, expected)) {
      failures.add('field $key enum must match Dart domain: $expected');
    }
  }

  expectEnum('s.c', domain.contests);
  final modes = domain.modes;
  expectEnum('s.m', modes);
  expectEnum('d.m', modes);
  expectEnum(
    's.a',
    domain.accents.map((accent) => accent['id']! as String).toList(),
  );
  expectEnum('s.ph', domain.phonics);
  final officialIds = (domain.difficulty['officialIds']! as List)
      .map((item) => '$item')
      .toList();
  expectEnum('d.id', <String>[
    ...officialIds,
    domain.difficulty['customId']! as String,
  ]);
  final expectedCustomFields = <String>{
    'src',
    'fp',
    'speed',
    'snr',
    'comp',
    'hiss',
    'clip',
    'hints',
    'stations',
    'overlap',
    'letters',
    'floor',
  };
  final actualCustomFields = fieldsByKey.entries
      .where((entry) => entry.key.startsWith('d.'))
      .map((entry) => entry.key.substring(2))
      .where((key) => !key.startsWith('b.'))
      .toSet()
      .difference(<String>{'id', 'm', 'pv', 'b'});
  if (!actualCustomFields.containsAll(expectedCustomFields)) {
    failures.add('custom difficulty field set is incomplete');
  }
}

bool _sameStringList(List<String> left, List<String> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

// SHA-256 of the frozen sample A token in test/fixtures/share_protocol/samples.json.
// Keeping only the digest avoids storing a credential-shaped literal in
// Sonar-scanned sources while still freezing the fixture token.
const String _fixedSampleADigest =
    '76103c0e6e888bb4e3ac23ebaed04a93b2fbac12f19236ee4da11311d620abb1';
const List<String> _baselineLegacyVectorNames = <String>[
  'personal-run',
  'challenge-with-vs',
  'jidx-snp-india-vs-win',
  'v2-custom-pileup',
];

void _validateFixtures(
  Map<String, Object?> registry,
  _DomainData domain,
  Map<String, Object?> rulesSamples,
  List<String> failures,
) {
  final protocol = _asMap(registry['protocol'], 'protocol');
  final states = _asMap(protocol['states'], 'protocol.states');
  final reasonCodes = _asList(
    protocol['reasonCodes'],
    'reasonCodes',
  ).map((item) => '$item').toSet();
  final summaryValues = _asList(
    states['summary'],
    'states.summary',
  ).map((item) => '$item').toSet();
  final validityValues = _asList(
    states['validity'],
    'states.validity',
  ).map((item) => '$item').toSet();
  final supportValues = _asList(
    states['support'],
    'states.support',
  ).map((item) => '$item').toSet();
  final operationResults = _asList(
    states['operationResults'],
    'states.operationResults',
  ).map((item) => '$item').toSet();
  final vectors = _asMap(registry['vectors'], 'vectors');
  final files = _asStringMap(vectors['files'], 'vectors.files');
  const requiredVectorFiles = <String>[
    'environments',
    'samples',
    'mutations',
    'strictInputs',
    'history',
    'runtime',
    'rulesSamples',
    'legacyVectors',
  ];
  for (final key in requiredVectorFiles) {
    final path = files[key];
    if (path == null || !File(path).existsSync()) {
      failures.add('vectors.files.$key is missing: $path');
    }
  }
  if (failures.isNotEmpty) return;

  final environments = _readJsonMap(files['environments']!);
  final samples = _readJsonMap(files['samples']!);
  final mutations = _readJsonMap(files['mutations']!);
  final strictInputs = _readJsonMap(files['strictInputs']!);
  final history = _readJsonMap(files['history']!);
  final runtime = _readJsonMap(files['runtime']!);
  final legacyVectors = _readJsonMap(files['legacyVectors']!);

  _validateExpectedSummary(
    'samples',
    summaryValues,
    validityValues,
    supportValues,
    failures,
  );
  final environmentId = _asString(vectors['environmentSet'], 'environmentSet');
  final envList = _asList(
    environments['environments'],
    'environments',
  ).map((item) => _asMap(item, 'environments[]')).toList(growable: false);
  Map<String, Object?>? env;
  for (final candidate in envList) {
    if (candidate['id'] == environmentId) env = candidate;
  }
  if (env == null) {
    failures.add('environment $environmentId is missing');
  } else {
    _validateEnvironment(env, registry, failures);
  }

  final sampleList = _asList(
    samples['samples'],
    'samples',
  ).map((item) => _asMap(item, 'samples[]')).toList(growable: false);
  final sampleMap = <String, Map<String, Object?>>{};
  final sampleTypeIds = <String, Set<String>>{};
  for (final sample in sampleList) {
    final id = _asString(sample['id'], 'sample.id');
    if (sampleMap.containsKey(id)) {
      failures.add('duplicate sample id: $id');
    }
    sampleMap[id] = sample;
    final rawJson = _asString(sample['rawJson'], 'sample.$id.rawJson');
    final token = _asString(sample['token'], 'sample.$id.token');
    final measurements = _asMap(
      sample['measurements'],
      'sample.$id.measurements',
    );
    _verifyTokenPayload('sample $id', rawJson, token, measurements, failures);
    final expected = _asMap(sample['expected'], 'sample.$id.expected');
    _validateExpected(
      'sample $id',
      expected,
      summaryValues,
      validityValues,
      supportValues,
      reasonCodes,
      operationResults,
      failures,
      requireCanForward: false,
    );
    if (id == 'A' && _sha256Text(token) != _fixedSampleADigest) {
      failures.add('sample A token must stay fixed');
    }
    if (sample['url'] is String &&
        sample['url'] != 'https://s.ssbrunner.com/#s=$token') {
      failures.add('sample $id url does not match its token');
    }
    if (sample['saveUrl'] is String &&
        sample['saveUrl'] != 'https://s.ssbrunner.com/#s=$token&m=save') {
      failures.add('sample $id saveUrl does not match its token');
    }
    final types = <String>{};
    _collectElementTypes(jsonDecode(rawJson), types);
    sampleTypeIds[id] = types;
  }
  for (final requiredId in _asList(
    vectors['requiredSampleIds'],
    'requiredSampleIds',
  ).map((item) => '$item')) {
    if (!sampleMap.containsKey(requiredId)) {
      failures.add('required sample missing: $requiredId');
    }
  }

  final typeList = _asList(
    registry['types'],
    'types',
  ).map((item) => _asMap(item, 'types[]')).toList(growable: false);
  final knownTypeIds = typeList.map((item) => '${item['id']}').toSet();
  for (final type in typeList) {
    final id = _asString(type['id'], 'type.id');
    final sampleIds = _asList(
      type['sampleIds'],
      '$id.sampleIds',
    ).map((item) => '$item').toList(growable: false);
    if (sampleIds.isEmpty) {
      failures.add('type $id must reference at least one sample');
    }
    for (final sampleId in sampleIds) {
      final sample = sampleMap[sampleId];
      if (sample == null) {
        failures.add('type $id references unknown sample $sampleId');
        continue;
      }
      final types = sampleTypeIds[sampleId] ?? const <String>{};
      if (!types.contains(id)) {
        failures.add('sample $sampleId does not contain type $id');
      }
    }
  }

  _validateMutations(
    mutations,
    summaryValues,
    validityValues,
    supportValues,
    reasonCodes,
    operationResults,
    failures,
  );
  _validateStrictInputs(strictInputs, reasonCodes, failures);
  _validateHistory(history, legacyVectors, registry, failures);
  _validateRuntime(runtime, failures);
  _validateRulesSamples(rulesSamples, domain, failures);
  for (final scenario in envList) {
    final resourceMap = _asMap(
      scenario['supportedResourceIds'],
      'environment.supportedResourceIds',
    );
    final supported = _asList(
      resourceMap['pool'],
      'environment.supportedResourceIds.pool',
    );
    if (!supported.contains('p1')) {
      failures.add('environment ${scenario['id']} must include test pool p1');
    }
  }
  if (knownTypeIds.length != typeList.length) {
    failures.add('duplicate type ids in registry');
  }
}

void _validateExpectedSummary(
  String label,
  Set<String> summaries,
  Set<String> validities,
  Set<String> supports,
  List<String> failures,
) {
  if (!summaries.containsAll(<String>[
    'supported',
    'partially_supported',
    'unsupported',
    'invalid',
  ])) {
    failures.add('$label: summary states are incomplete');
  }
  if (!validities.containsAll(<String>[
    'verified',
    'unverifiable',
    'partially_invalid',
    'invalid',
  ])) {
    failures.add('$label: validity states are incomplete');
  }
  if (!supports.containsAll(<String>['full', 'partial', 'unknown'])) {
    failures.add('$label: support states are incomplete');
  }
}

void _validateEnvironment(
  Map<String, Object?> env,
  Map<String, Object?> registry,
  List<String> failures,
) {
  final supported = _asList(
    env['supportedTypeIds'],
    'supportedTypeIds',
  ).map((item) => '$item').toSet();
  final registered = _asList(
    registry['types'],
    'types',
  ).map((item) => '${_asMap(item, 'types[]')['id']}').toSet();
  if (!supported.containsAll(registered)) {
    failures.add('environment must support all registered types');
  }
  final capabilities = _asList(
    env['supportedCapabilities'],
    'supportedCapabilities',
  );
  if (capabilities.isNotEmpty) {
    failures.add('baseline environment must not support unknown capabilities');
  }
  final missing = _asList(
    env['missingCapabilities'],
    'missingCapabilities',
  ).map((item) => '$item').toSet();
  for (final id in <String>['chart', 'echo', 'scoring.team.1']) {
    if (!missing.contains(id)) {
      failures.add('environment must list missing capability $id');
    }
  }
  final resources = _asMap(env['supportedResourceIds'], 'supportedResourceIds');
  final ids = _asList(
    registry['resources'],
    'resources',
  ).map((item) => '${_asMap(item, 'resources[]')['id']}').toSet();
  for (final category in <String>['pool', 'audio', 'rules']) {
    final values = _asList(
      resources[category],
      'supportedResourceIds.$category',
    ).map((item) => '$item').toList(growable: false);
    if (values.isEmpty || !ids.contains(values.first)) {
      failures.add(
        'environment must reference a registered $category resource',
      );
    }
  }
  final phase1 = _asMap(env['phase1'], 'environment.phase1');
  for (final key in <String>['d', 's', 'configApply']) {
    if (phase1[key] != 'preview_only') {
      failures.add('environment.phase1.$key must be preview_only');
    }
  }
}

void _validateMutations(
  Map<String, Object?> mutations,
  Set<String> summaries,
  Set<String> validities,
  Set<String> supports,
  Set<String> reasonCodes,
  Set<String> operationResults,
  List<String> failures,
) {
  final ids = <String>{};
  final cases = _asList(mutations['cases'], 'mutations.cases');
  for (final raw in cases) {
    final item = _asMap(raw, 'mutations.cases[]');
    final id = _asString(item['id'], 'mutation.id');
    if (!ids.add(id)) failures.add('duplicate mutation id: $id');
    final rawJson = _asString(item['mutatedRawJson'], 'mutation.$id.rawJson');
    final token = _asString(item['token'], 'mutation.$id.token');
    final measurements = item['measurements'] is Map
        ? _asMap(item['measurements'], 'mutation.$id.measurements')
        : <String, Object?>{};
    _verifyTokenPayload('mutation $id', rawJson, token, measurements, failures);
    _validateExpected(
      'mutation $id',
      _asMap(item['expected'], 'mutation.$id.expected'),
      summaries,
      validities,
      supports,
      reasonCodes,
      operationResults,
      failures,
      requireCanForward: true,
    );
  }
}

void _validateStrictInputs(
  Map<String, Object?> strictInputs,
  Set<String> reasonCodes,
  List<String> failures,
) {
  final ids = <String>{};
  final cases = _asList(strictInputs['cases'], 'strict_inputs.cases');
  for (final raw in cases) {
    final item = _asMap(raw, 'strict_inputs.cases[]');
    final id = _asString(item['id'], 'strict.id');
    if (!ids.add(id)) failures.add('duplicate strict input id: $id');
    if (_asString(item['kind'], 'strict.$id.kind').isEmpty) {
      failures.add('strict $id kind is empty');
    }
    _asMap(item['input'], 'strict.$id.input');
    final expected = _asMap(item['expected'], 'strict.$id.expected');
    final reason = _asString(expected['reason'], 'strict.$id.reason');
    if (reason != 'none' && !reasonCodes.contains(reason)) {
      failures.add('strict $id reason $reason is not a registered reason code');
    }
    if (reason != 'none' &&
        _asString(
          expected['minimalErrorScope'],
          'strict.$id.minimalErrorScope',
        ).isEmpty) {
      failures.add('strict $id minimalErrorScope is empty');
    }
    _asBool(expected['forwardable'], 'strict.$id.forwardable');
    final affected = _asList(
      expected['affectedOperations'],
      'strict.$id.affectedOperations',
    ).map((item) => '$item').toList(growable: false);
    for (final op in affected) {
      if (!<String>{
        'view',
        'forward',
        'savePoster',
        'd',
        's',
        'c',
      }.contains(op)) {
        failures.add('strict $id affects unknown operation $op');
      }
    }
  }
}

void _validateHistory(
  Map<String, Object?> history,
  Map<String, Object?> legacyVectors,
  Map<String, Object?> registry,
  List<String> failures,
) {
  if (history['legacyVectorsFile'] != _shareVectorsPath) {
    failures.add('history.legacyVectorsFile must point to $_shareVectorsPath');
  }
  final listedIds = _asList(
    history['legacyVectorIds'],
    'history.legacyVectorIds',
  ).map((item) => '$item').toList(growable: false);
  final vectors = _asList(legacyVectors['vectors'], 'legacyVectors.vectors')
      .map((item) => _asMap(item, 'legacyVectors.vectors[]'))
      .toList(growable: false);
  if (vectors.length < _baselineLegacyVectorNames.length) {
    failures.add('legacy vector file lost baseline vectors');
  }
  for (var index = 0; index < _baselineLegacyVectorNames.length; index++) {
    if (index >= vectors.length ||
        vectors[index]['name'] != _baselineLegacyVectorNames[index]) {
      failures.add('legacy vector order changed at index $index');
    }
  }
  final vectorNames = vectors.map((item) => '${item['name']}').toSet();
  for (final name in _baselineLegacyVectorNames) {
    if (!listedIds.contains(name)) {
      failures.add('history must reference legacy vector $name');
    }
  }
  for (final name in listedIds) {
    if (!vectorNames.contains(name)) {
      failures.add('history references unknown legacy vector $name');
    }
  }
  for (final vector in vectors) {
    if (vector['token'] is! String || vector['json'] is! Map) {
      failures.add('legacy vector ${vector['name']} lacks token or json');
    }
  }
  final allowlist = _asList(
    history['executionAllowlist'],
    'executionAllowlist',
  );
  if (allowlist.isNotEmpty) {
    failures.add('history executionAllowlist must stay empty in phase 1');
  }
  final registryLegacy = _asMap(registry['legacy'], 'legacy');
  final registryAllowlist = _asList(
    registryLegacy['executionAllowlist'],
    'legacy.executionAllowlist',
  );
  if (registryAllowlist.isNotEmpty) {
    failures.add('registry legacy executionAllowlist must stay empty');
  }
  final caseIds = <String>{};
  final cases = _asList(history['cases'], 'history.cases');
  for (final raw in cases) {
    final item = _asMap(raw, 'history.cases[]');
    final id = _asString(item['id'], 'history.id');
    if (!caseIds.add(id)) failures.add('duplicate history case id: $id');
    final format = _asString(item['format'], 'history.$id.format');
    if (format != 'v1' && format != 'v2') {
      failures.add('history $id format must be v1 or v2');
    }
    final expected = _asMap(item['expected'], 'history.$id.expected');
    final conclusion = _asString(
      expected['conclusion'],
      'history.$id.expected.conclusion',
    );
    if (!<String>{
      'legacy_missing',
      'retired',
      'conflict',
      'malformed',
    }.contains(conclusion)) {
      failures.add('history $id has invalid conclusion $conclusion');
    }
    if (expected['executable'] == true) {
      failures.add('history $id must not be executable');
    }
    final rawJson = item['rawJson'];
    if (rawJson is String) {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        failures.add('history $id rawJson is not an object');
      } else {
        final version = decoded['v'];
        if (version is int && version > 0 && 'v$version' != format) {
          failures.add('history $id format conflicts with raw v');
        }
      }
    }
  }
}

void _validateRuntime(Map<String, Object?> runtime, List<String> failures) {
  final ids = <String>{};
  final cases = _asList(runtime['cases'], 'runtime.cases');
  for (final raw in cases) {
    final item = _asMap(raw, 'runtime.cases[]');
    final id = _asString(item['id'], 'runtime.id');
    if (!ids.add(id)) failures.add('duplicate runtime case id: $id');
    final kind = _asString(item['kind'], 'runtime.$id.kind');
    _asMap(item['expected'], 'runtime.$id.expected');
    switch (kind) {
      case 'normal_draw':
        final draws = _asList(item['draws'], 'runtime.$id.draws');
        if (draws.length != 30) {
          failures.add('runtime $id must contain 30 draws');
        }
        final streams = _asMap(item['streams'], 'runtime.$id.streams');
        for (final stream in <String>[
          'practice2.region',
          'practice2.call',
          'exchange',
        ]) {
          final entry = _asMap(streams[stream], 'runtime.$id.streams.$stream');
          for (final field in <String>[
            'derivedInitial',
            'firstOutput',
            'consumed',
            'finalState',
          ]) {
            _asInt(entry[field], 'runtime.$id.streams.$stream.$field');
          }
        }
      case 'normal_draw_exhausted':
        _asInt(item['requestNumber'], 'runtime.$id.requestNumber');
      case 'unbiased_rejection':
        _asList(item['inputs'], 'runtime.$id.inputs');
        _asInt(item['expectedIndex'], 'runtime.$id.expectedIndex');
      case 'single_candidate':
        _asInt(item['randomRequests'], 'runtime.$id.randomRequests');
      case 'pool_and_pileup':
        final steps = _asList(item['steps'], 'runtime.$id.steps');
        if (steps.isEmpty) {
          failures.add('runtime $id steps must not be empty');
        }
      case 'phonics_mixed':
        final dirs = _asList(
          item['expectedDirectories'],
          'runtime.$id.expectedDirectories',
        );
        if (dirs.length != 5) {
          failures.add('runtime $id must expect five directory choices');
        }
        _asInt(item['derivedInitial'], 'runtime.$id.derivedInitial');
      case 'fault_injection':
        final scenarios = _asList(item['scenarios'], 'runtime.$id.scenarios');
        if (scenarios.length != 7) {
          failures.add('runtime $id must list seven fault scenarios');
        }
      default:
        failures.add('runtime $id has unknown kind $kind');
    }
  }
}

void _validateRulesSamples(
  Map<String, Object?> rulesSamples,
  _DomainData domain,
  List<String> failures,
) {
  final shared = _asMap(rulesSamples['shared'], 'rules_samples.shared');
  for (final key in <String>['dedupKey', 'correctness', 'duration', 'ending']) {
    if (!shared.containsKey(key)) failures.add('rules_samples.shared.$key');
  }
  final contests = _asMap(rulesSamples['contests'], 'rules_samples.contests');
  if (contests.keys.toSet().length != domain.contests.length ||
      !domain.contests.every(contests.containsKey)) {
    failures.add('rules_samples.contests must cover all contests');
  }
  for (final contest in domain.contests) {
    final list = _asList(contests[contest], 'rules_samples.$contest');
    if (list.isEmpty) {
      failures.add('rules_samples.$contest must not be empty');
    }
    final ids = <String>{};
    for (final raw in list) {
      final sample = _asMap(raw, 'rules_samples.$contest[]');
      final id = _asString(sample['id'], 'rules_samples.$contest.id');
      if (!ids.add(id)) {
        failures.add('duplicate rules sample id $contest/$id');
      }
      _asMap(sample['station'], 'rules_samples.$contest.station');
      final qsos = _asList(sample['qsos'], 'rules_samples.$contest.qsos');
      if (qsos.isEmpty) {
        failures.add('rules_samples $contest/$id has no qsos');
      }
      final expected = _asMap(
        sample['expected'],
        'rules_samples.$contest.expected',
      );
      for (final key in <String>['count', 'multiple', 'score']) {
        _asInt(expected[key], 'rules_samples.$contest.$id.$key');
      }
    }
  }
}

void _verifyTokenPayload(
  String label,
  String rawJson,
  String token,
  Map<String, Object?> measurements,
  List<String> failures,
) {
  try {
    final jsonBytes = utf8.encode(rawJson);
    final compressed = _decodeBase64UrlStrict(token);
    final inflated = ZLibCodec(raw: true).decode(compressed);
    final inflatedText = utf8.decode(inflated);
    if (inflatedText != rawJson) {
      failures.add('$label token does not inflate to rawJson');
    }
    if (jsonBytes.length != inflated.length) {
      failures.add('$label jsonBytes mismatch');
    }
    if (measurements['jsonBytes'] is int &&
        measurements['jsonBytes'] != jsonBytes.length) {
      failures.add('$label measurement jsonBytes mismatch');
    }
    if (measurements['rawDeflateBytes'] is int &&
        measurements['rawDeflateBytes'] != compressed.length) {
      failures.add('$label measurement rawDeflateBytes mismatch');
    }
    if (measurements['tokenChars'] is int &&
        measurements['tokenChars'] != token.length) {
      failures.add('$label measurement tokenChars mismatch');
    }
    if (measurements['saveLinkBytes'] is int &&
        measurements['saveLinkBytes'] != 34 + token.length) {
      failures.add('$label measurement saveLinkBytes mismatch');
    }
  } on FormatException catch (error) {
    failures.add('$label invalid token payload: ${error.message}');
  }
}

List<int> _decodeBase64UrlStrict(String token) {
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(token)) {
    throw const FormatException('token is not unpadded base64url');
  }
  if (token.length % 4 == 1) {
    throw const FormatException('invalid base64url length');
  }
  final padding = '=' * ((4 - token.length % 4) % 4);
  final bytes = base64Url.decode('$token$padding');
  final reencoded = base64Url.encode(bytes).replaceAll('=', '');
  if (reencoded != token) {
    throw const FormatException('non-canonical base64url trailing bits');
  }
  return bytes;
}

void _validateExpected(
  String label,
  Map<String, Object?> expected,
  Set<String> summaries,
  Set<String> validities,
  Set<String> supports,
  Set<String> reasonCodes,
  Set<String> operationResults,
  List<String> failures, {
  required bool requireCanForward,
}) {
  final parse = _asMap(expected['parse'], '$label.expected.parse');
  final summary = _asString(parse['summary'], '$label.parse.summary');
  final validity = _asString(parse['validity'], '$label.parse.validity');
  final support = _asString(parse['support'], '$label.parse.support');
  if (!summaries.contains(summary)) {
    failures.add('$label has unknown summary $summary');
  }
  if (!validities.contains(validity)) {
    failures.add('$label has unknown validity $validity');
  }
  if (!supports.contains(support)) {
    failures.add('$label has unknown support $support');
  }
  final diagnostics = _asList(
    expected['diagnostics'],
    '$label.expected.diagnostics',
  );
  for (final raw in diagnostics) {
    final diagnostic = _asMap(raw, '$label.diagnostics[]');
    final path = _asString(diagnostic['path'], '$label.diagnostic.path');
    if (path.isNotEmpty && !path.startsWith('/')) {
      failures.add('$label diagnostic path must start with /: $path');
    }
    final reason = _asString(diagnostic['reason'], '$label.diagnostic.reason');
    if (!reasonCodes.contains(reason)) {
      failures.add('$label diagnostic reason is unknown: $reason');
    }
  }
  final operations = _asMap(expected['operations'], '$label.operations');
  for (final op in <String>['view', 'forward', 'savePoster', 'd', 's', 'c']) {
    final value = operations[op];
    if (value is! String || !operationResults.contains(value)) {
      failures.add('$label operation $op has invalid result $value');
    }
  }
  if (requireCanForward && expected['canForward'] is! bool) {
    failures.add('$label expected.canForward must be boolean');
  }
}

void _collectElementTypes(Object? value, Set<String> types) {
  if (value is Map) {
    final type = value['t'];
    if (type is String) types.add(type);
    for (final entry in value.entries) {
      if (entry.key == 'e') {
        final children = entry.value;
        if (children is List) {
          for (final child in children) {
            _collectElementTypes(child, types);
          }
        }
      }
    }
  }
}

String? _gitShow(String ref, String path) {
  final result = Process.runSync(
    'git',
    <String>['show', '$ref:$path'],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) return null;
  return result.stdout as String;
}

void _validateBaseRef(
  String baseRef,
  Map<String, Object?> registry,
  _ComputedResources resources,
  List<String> failures,
) {
  final oldRegistryText = _gitShow(baseRef, _registryPath);
  if (oldRegistryText == null) {
    stdout.writeln('base ref $baseRef has no $_registryPath; skipped diff');
    return;
  }
  final oldRegistry = _asMap(
    jsonDecode(oldRegistryText),
    '$baseRef:$_registryPath',
  );
  _compareProtocolConstraints(oldRegistry, registry, failures);
  _compareTypesAndFields(oldRegistry, registry, failures);
  _compareOperations(oldRegistry, registry, failures);
  _compareCapabilities(oldRegistry, registry, failures);
  _compareBehaviorProfiles(oldRegistry, registry, failures);
  _compareLegacy(oldRegistry, registry, failures);
  _compareResources(oldRegistry, registry, failures);

  const fixtureCollections = <String, String>{
    'environments.json': 'environments',
    'samples.json': 'samples',
    'mutations.json': 'cases',
    'strict_inputs.json': 'cases',
    'history.json': 'cases',
    'runtime.json': 'cases',
  };
  for (final entry in fixtureCollections.entries) {
    final path = 'test/fixtures/share_protocol/${entry.key}';
    final oldText = _gitShow(baseRef, path);
    if (oldText == null) continue;
    final oldJson = _asMap(jsonDecode(oldText), '$baseRef:$path');
    final newJson = _readJsonMap(path);
    _requireExactByIdPrefix(
      _asList(oldJson[entry.value], '$path.$entry.value'),
      _asList(newJson[entry.value], '$path.${entry.value}'),
      entry.key,
      failures,
    );
  }
  final oldHistoryText = _gitShow(
    baseRef,
    'test/fixtures/share_protocol/history.json',
  );
  if (oldHistoryText != null) {
    final oldHistory = _asMap(
      jsonDecode(oldHistoryText),
      '$baseRef:history.json',
    );
    final newHistory = _readJsonMap(
      'test/fixtures/share_protocol/history.json',
    );
    final oldIds = _asList(
      oldHistory['legacyVectorIds'],
      'legacyVectorIds',
    ).map((item) => '$item').toList(growable: false);
    final newIds = _asList(
      newHistory['legacyVectorIds'],
      'legacyVectorIds',
    ).map((item) => '$item').toList(growable: false);
    if (newIds.length < oldIds.length ||
        !_sameStringList(newIds.take(oldIds.length).toList(), oldIds)) {
      failures.add('history.json must append legacyVectorIds only');
    }
  }
  final oldVectorsText = _gitShow(baseRef, _shareVectorsPath);
  if (oldVectorsText != null) {
    final oldVectors = _asMap(jsonDecode(oldVectorsText), 'legacyVectors');
    final newVectors = _readJsonMap(_shareVectorsPath);
    final oldList = _asList(oldVectors['vectors'], 'vectors');
    final newList = _asList(newVectors['vectors'], 'vectors');
    if (newList.length < oldList.length) {
      failures.add('$_shareVectorsPath must not remove vectors');
    } else {
      for (var index = 0; index < oldList.length; index++) {
        if (_canonicalJson(oldList[index]) != _canonicalJson(newList[index])) {
          failures.add('$_shareVectorsPath changed existing vector $index');
        }
      }
    }
  }
  _compareRulesSamples(baseRef, failures);
}

void _compareProtocolConstraints(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  if (_canonicalJson(oldRegistry['protocol']) !=
      _canonicalJson(newRegistry['protocol'])) {
    failures.add(
      'protocol constraints changed; publish a new protocol version instead '
      'of editing an existing release',
    );
  }
}

void _compareTypesAndFields(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  Map<String, Map<String, Object?>> typeMap(Map<String, Object?> registry) {
    final result = <String, Map<String, Object?>>{};
    for (final raw in _asList(registry['types'], 'types')) {
      final type = _asMap(raw, 'types[]');
      result['${type['parentPath']}|${type['id']}'] = type;
    }
    return result;
  }

  final oldTypes = typeMap(oldRegistry);
  final newTypes = typeMap(newRegistry);
  for (final entry in oldTypes.entries) {
    final oldType = entry.value;
    final newType = newTypes[entry.key];
    if (newType == null) {
      failures.add('type ${entry.key} was removed');
      continue;
    }
    for (final key in <String>[
      'name',
      'cardinality',
      'maxPerParent',
      'handlers',
      'status',
    ]) {
      if (_canonicalJson(oldType[key]) != _canonicalJson(newType[key])) {
        failures.add('type ${entry.key} changed $key');
      }
    }
    final oldAllowed = _asList(
      oldType['allowedChildTypes'],
      'allowedChildTypes',
    ).map((item) => '$item').toSet();
    final newAllowed = _asList(
      newType['allowedChildTypes'],
      'allowedChildTypes',
    ).map((item) => '$item').toSet();
    if (!newAllowed.containsAll(oldAllowed)) {
      failures.add('type ${entry.key} removed allowed child types');
    }
  }
  final newFields = <String, Map<String, Object?>>{};
  for (final raw in _asList(newRegistry['fields'], 'fields')) {
    final field = _asMap(raw, 'fields[]');
    newFields['${field['owner']}.${field['key']}'] = field;
  }
  for (final raw in _asList(oldRegistry['fields'], 'fields')) {
    final oldField = _asMap(raw, 'fields[]');
    final key = '${oldField['owner']}.${oldField['key']}';
    final newField = newFields[key];
    if (newField == null) {
      failures.add('field $key was removed');
      continue;
    }
    if (_canonicalJson(oldField) != _canonicalJson(newField)) {
      failures.add('field $key changed its existing contract');
    }
  }
}

void _compareOperations(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  final oldOps = <String, Map<String, Object?>>{};
  for (final raw in _asList(oldRegistry['operations'], 'operations')) {
    final op = _asMap(raw, 'operations[]');
    oldOps['${op['id']}'] = op;
  }
  final newOps = <String, Map<String, Object?>>{};
  for (final raw in _asList(newRegistry['operations'], 'operations')) {
    final op = _asMap(raw, 'operations[]');
    newOps['${op['id']}'] = op;
  }
  for (final entry in oldOps.entries) {
    final oldOp = entry.value;
    final newOp = newOps[entry.key];
    if (newOp == null) {
      failures.add('operation ${entry.key} was removed');
      continue;
    }
    if (oldOp['applicableWhen'] != newOp['applicableWhen']) {
      failures.add('operation ${entry.key} changed applicableWhen');
    }
    Set<String> stringSet(Object? value) =>
        _asList(value, 'list').map((item) => '$item').toSet();
    if (!stringSet(newOp['requiredInputs'])
        .containsAll(stringSet(oldOp['requiredInputs']))) {
      failures.add('operation ${entry.key} relaxed requiredInputs');
    }
    if (!stringSet(newOp['blockedBy'])
        .containsAll(stringSet(oldOp['blockedBy']))) {
      failures.add('operation ${entry.key} relaxed blockedBy');
    }
    if (!stringSet(newOp['inherits'])
        .containsAll(stringSet(oldOp['inherits']))) {
      failures.add('operation ${entry.key} relaxed inheritance');
    }
  }
}

void _compareCapabilities(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  final newById = <String, String>{};
  for (final raw in _asList(newRegistry['capabilities'], 'capabilities')) {
    final capability = _asMap(raw, 'capabilities[]');
    newById['${capability['id']}'] = _canonicalJson(capability);
  }
  for (final raw in _asList(oldRegistry['capabilities'], 'capabilities')) {
    final capability = _asMap(raw, 'capabilities[]');
    final id = '${capability['id']}';
    if (newById[id] != _canonicalJson(capability)) {
      failures.add('capability $id was removed or changed');
    }
  }
}

void _compareBehaviorProfiles(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  Object? strip(Object? value) {
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries)
          if (entry.key != 'sourceDependencies')
            '${entry.key}': strip(entry.value),
      };
    }
    if (value is List) return value.map(strip).toList(growable: false);
    return value;
  }

  if (_canonicalJson(strip(oldRegistry['behaviorProfiles'])) !=
      _canonicalJson(strip(newRegistry['behaviorProfiles']))) {
    failures.add('behavior profile identifiers changed; allocate new IDs');
  }
}

void _compareLegacy(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  final oldLegacy = _asMap(oldRegistry['legacy'], 'legacy');
  final newLegacy = _asMap(newRegistry['legacy'], 'legacy');
  Set<String> allowlist(Object? value) =>
      _asList(value, 'executionAllowlist').map((item) => '$item').toSet();
  final oldAllow = allowlist(oldLegacy['executionAllowlist']);
  final newAllow = allowlist(newLegacy['executionAllowlist']);
  if (!newAllow.containsAll(oldAllow)) {
    failures.add('legacy executionAllowlist removed entries');
  }
  final newFormats = <String, String>{};
  for (final raw in _asList(newLegacy['formats'], 'legacy.formats')) {
    final format = _asMap(raw, 'legacy.formats[]');
    newFormats['${format['format']}'] = _canonicalJson(format);
  }
  for (final raw in _asList(oldLegacy['formats'], 'legacy.formats')) {
    final format = _asMap(raw, 'legacy.formats[]');
    final name = '${format['format']}';
    if (newFormats[name] != _canonicalJson(format)) {
      failures.add('legacy format $name was removed or changed');
    }
  }
}

void _compareResources(
  Map<String, Object?> oldRegistry,
  Map<String, Object?> newRegistry,
  List<String> failures,
) {
  final oldResources = <String, Map<String, Object?>>{};
  for (final raw in _asList(oldRegistry['resources'], 'resources')) {
    final entry = _asMap(raw, 'resources[]');
    oldResources['${entry['id']}'] = entry;
  }
  final newResources = <String, Map<String, Object?>>{};
  for (final raw in _asList(newRegistry['resources'], 'resources')) {
    final entry = _asMap(raw, 'resources[]');
    newResources['${entry['id']}'] = entry;
  }
  final prefixes = <String, String>{'pool': 'p', 'audio': 'a', 'rules': 'r'};
  final maxOldNumber = <String, int>{};
  for (final entry in oldResources.entries) {
    final oldEntry = entry.value;
    final newEntry = newResources[entry.key];
    if (newEntry == null) {
      failures.add('resource ${entry.key} was removed; IDs are never recycled');
      continue;
    }
    if (_canonicalJson(oldEntry) != _canonicalJson(newEntry)) {
      failures.add('resource ${entry.key} was rebound to different content');
    }
    final category = '${oldEntry['category']}';
    final prefix = prefixes[category];
    final match = prefix == null
        ? null
        : RegExp('^$prefix(\\d+)\$').firstMatch(entry.key);
    if (match != null) {
      final number = int.parse(match.group(1)!);
      if ((maxOldNumber[category] ?? 0) < number) {
        maxOldNumber[category] = number;
      }
    }
  }
  final added = <String>[];
  for (final entry in newResources.entries) {
    if (oldResources.containsKey(entry.key)) continue;
    added.add(entry.key);
    final category = '${entry.value['category']}';
    final prefix = prefixes[category];
    final match = prefix == null
        ? null
        : RegExp('^$prefix(\\d+)\$').firstMatch(entry.key);
    if (match == null) {
      failures.add('new resource ${entry.key} has invalid category/id');
      continue;
    }
    final number = int.parse(match.group(1)!);
    if (number <= (maxOldNumber[category] ?? 0)) {
      failures.add(
        'new resource ${entry.key} reuses or precedes an existing number',
      );
    }
  }
  if (added.isNotEmpty) {
    added.sort(_compareUtf8);
    stdout.writeln(
      'resource diff vs base: +${added.length} '
      '(${added.take(8).join(', ')}${added.length > 8 ? ', ...' : ''})',
    );
  } else if (oldResources.isNotEmpty) {
    stdout.writeln('resource diff vs base: no new resources');
  }
}

void _requireExactByIdPrefix(
  List<Object?> oldList,
  List<Object?> newList,
  String label,
  List<String> failures,
) {
  final newById = <String, String>{};
  for (final raw in newList) {
    final map = _asMap(raw, '$label[]');
    newById['${map['id']}'] = _canonicalJson(map);
  }
  for (final raw in oldList) {
    final oldMap = _asMap(raw, '$label[]');
    final id = '${oldMap['id']}';
    final current = newById[id];
    if (current == null) {
      failures.add('$label removed case $id');
    } else if (current != _canonicalJson(oldMap)) {
      failures.add('$label changed existing case $id');
    }
  }
}

void _compareRulesSamples(String baseRef, List<String> failures) {
  final oldText = _gitShow(baseRef, _rulesSamplesPath);
  if (oldText == null) return;
  final oldJson = _asMap(jsonDecode(oldText), '$baseRef:$_rulesSamplesPath');
  final newJson = _readJsonMap(_rulesSamplesPath);
  final oldContests = _asMap(oldJson['contests'], 'old.contests');
  final newContests = _asMap(newJson['contests'], 'new.contests');
  for (final entry in oldContests.entries) {
    final newList = newContests[entry.key];
    if (newList is! List) {
      failures.add('rules_samples removed contest ${entry.key}');
      continue;
    }
    _requireExactByIdPrefix(
      _asList(entry.value, 'old.${entry.key}'),
      newList,
      'rules_samples.${entry.key}',
      failures,
    );
  }
  final oldShared = _asMap(oldJson['shared'], 'old.shared');
  final newShared = _asMap(newJson['shared'], 'new.shared');
  _requireExactByIdPrefix(
    _asList(
      _asMap(oldShared['dedupKey'], 'old.dedupKey')['cases'],
      'old.dedupKey.cases',
    ),
    _asList(
      _asMap(newShared['dedupKey'], 'new.dedupKey')['cases'],
      'new.dedupKey.cases',
    ),
    'rules_samples.dedupKey',
    failures,
  );
  _requireExactByIdPrefix(
    _asList(
      _asMap(oldShared['correctness'], 'old.correctness')['cases'],
      'old.correctness.cases',
    ),
    _asList(
      _asMap(newShared['correctness'], 'new.correctness')['cases'],
      'new.correctness.cases',
    ),
    'rules_samples.correctness',
    failures,
  );
}

Object? _stripKeys(Object? value, Set<String> keys) {
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries)
        if (!keys.contains('${entry.key}'))
          '${entry.key}': _stripKeys(entry.value, keys),
    };
  }
  if (value is List) {
    return value.map((item) => _stripKeys(item, keys)).toList(growable: false);
  }
  return value;
}

Map<String, Object?> _buildPublicData(
  Map<String, Object?> registry,
  _DomainData domain,
  _ComputedResources resources,
  Map<String, Object?> voiceMeta,
) {
  final domainJson = <String, Object?>{...domain.toJson(), 'voice': voiceMeta};
  final publicData = <String, Object?>{
    'registryVersion': registry['registryVersion'],
    'protocol': registry['protocol'],
    'types': _stripKeys(registry['types'], <String>{'sampleIds'}),
    'fields': registry['fields'],
    'operations': registry['operations'],
    'capabilities': registry['capabilities'],
    'resources': registry['resources'],
    'behaviorProfiles': _stripKeys(registry['behaviorProfiles'], <String>{
      'sourceDependencies',
    }),
    'legacy': registry['legacy'],
    'domain': domainJson,
  };
  return _asMap(_sortJsonValue(publicData), 'publicData');
}

String _buildGeneratedDart(Map<String, Object?> publicData) {
  final buffer = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND.')
    ..writeln(
      '// Regenerate: dart run tool/share_protocol/bin/generate_share_protocol.dart',
    )
    ..writeln('// Source: protocol/share/registry.json + Dart domain tables')
    ..writeln('// ignore_for_file: type=lint')
    ..writeln()
    ..writeln('/// Version of the share protocol contract registry.')
    ..writeln(
      'const int shareProtocolRegistryVersion = '
      "${publicData['registryVersion']};",
    )
    ..writeln()
    ..writeln('/// Generated share protocol metadata shared by Dart readers.')
    ..write('const Map<String, Object?> shareProtocolRegistry = ')
    ..write(_dartLiteral(publicData, 0))
    ..writeln(';');
  return buffer.toString();
}

String _dartLiteral(Object? value, int indent) {
  final pad = '  ' * indent;
  if (value == null) return 'null';
  if (value is bool || value is int) return '$value';
  if (value is String) return _dartString(value);
  if (value is List) {
    if (value.isEmpty) return '<Object?>[]';
    final buffer = StringBuffer('<Object?>[\n');
    for (final item in value) {
      buffer
        ..write('$pad  ')
        ..write(_dartLiteral(item, indent + 1))
        ..writeln(',');
    }
    buffer
      ..write(pad)
      ..write(']');
    return buffer.toString();
  }
  if (value is Map) {
    if (value.isEmpty) return '<String, Object?>{}';
    final keys = value.keys.map((key) => '$key').toList(growable: false)
      ..sortedUtf8();
    final buffer = StringBuffer('<String, Object?>{\n');
    for (final key in keys) {
      buffer
        ..write('$pad  ')
        ..write(_dartString(key))
        ..write(': ')
        ..write(_dartLiteral(value[key], indent + 1))
        ..writeln(',');
    }
    buffer
      ..write(pad)
      ..write('}');
    return buffer.toString();
  }
  return _dartString('$value');
}

String _dartString(String value) {
  final buffer = StringBuffer("'");
  for (final rune in value.runes) {
    switch (rune) {
      case 0x27:
        buffer
          ..write(_backslash)
          ..write("'");
      case 0x5c:
        buffer.write(_backslash * 2);
      case 0x24:
        buffer
          ..write(_backslash)
          ..write(r'$');
      case 0x0a:
        buffer.write(r'\n');
      case 0x0d:
        buffer.write(r'\r');
      case 0x09:
        buffer.write(r'\t');
      default:
        if (rune < 0x20 || rune > 0x7e) {
          buffer.write('\\u{${rune.toRadixString(16)}}');
        } else {
          buffer.write(String.fromCharCode(rune));
        }
    }
  }
  buffer.write("'");
  return buffer.toString();
}

String _formatDart(String source) {
  final tempDir = Directory.systemTemp.createTempSync('share_protocol_');
  try {
    final target = File('${tempDir.path}/registry.g.dart')
      ..writeAsStringSync(source, flush: true);
    final result = Process.runSync(Platform.resolvedExecutable, <String>[
      'format',
      '--output=show',
      target.path,
    ]);
    if (result.exitCode != 0) {
      throw FormatException('dart format failed: ${result.stderr}');
    }
    final output = result.stdout as String;
    return output.replaceFirst(
      RegExp(r'\nFormatted \d+ files?.*\n?$', dotAll: true),
      '\n',
    );
  } finally {
    tempDir.deleteSync(recursive: true);
  }
}

String _buildGeneratedJs(Map<String, Object?> publicData) {
  final json = const JsonEncoder.withIndent('  ')
      .convert(_sortJsonValue(publicData));
  final buffer = StringBuffer()
    ..writeln('/* GENERATED CODE - DO NOT MODIFY BY HAND.')
    ..writeln(
      ' * Regenerate: dart run tool/share_protocol/bin/generate_share_protocol.dart',
    )
    ..writeln(' * Source: protocol/share/registry.json + Dart domain tables')
    ..writeln(' */')
    ..writeln('(function (root, factory) {')
    ..writeln("  if (typeof module === 'object' && module.exports) {")
    ..writeln('    module.exports = factory();')
    ..writeln('  } else {')
    ..writeln('    root.SSBShareProtocol = factory();')
    ..writeln('  }')
    ..writeln(
      "})(typeof globalThis !== 'undefined' ? globalThis : this, function () {",
    )
    ..writeln("  'use strict';")
    ..writeln('  return $json;')
    ..writeln('});');
  return buffer.toString();
}

String _buildProtocolManifest(
  Map<String, Object?> registry,
  String generatedJs,
  List<String> failures,
) {
  final indexFile = File(_indexHtmlPath);
  if (!indexFile.existsSync()) {
    failures.add('missing $_indexHtmlPath');
    return _canonicalJson(<String, Object?>{});
  }
  final html = indexFile.readAsStringSync();
  final rawSrcs = RegExp(
    r'''<script[^>]*\bsrc=["']([^"']+)["']''',
    caseSensitive: false,
  ).allMatches(html).map((match) => match.group(1)!).toList(growable: false);
  if (!rawSrcs.contains('/protocol.generated.js')) {
    failures.add('index.html must reference /protocol.generated.js');
  }
  final scriptPaths =
      rawSrcs
          .where((src) => src.startsWith('/'))
          .map((src) => src.substring(1))
          .toSet()
          .toList(growable: false)
        ..sortedUtf8();
  final scriptEntries = <Map<String, Object?>>[];
  for (final path in scriptPaths) {
    String sha;
    if (path == 'protocol.generated.js') {
      sha = _sha256Text(generatedJs);
    } else {
      final file = File('$_sharePublicDir/$path');
      if (!file.existsSync()) {
        failures.add('index.html references missing script: $path');
        sha = '';
      } else {
        sha = _sha256Bytes(file.readAsBytesSync());
      }
    }
    scriptEntries.add(<String, Object?>{'path': path, 'sha256': sha});
  }
  final dataSha = _sha256Text(generatedJs);
  final sortedSrcs =
      rawSrcs
          .where((src) => src.startsWith('/'))
          .toSet()
          .toList(growable: false)
        ..sortedUtf8();
  final manifest = <String, Object?>{
    'manifestVersion': 1,
    'releaseId': _releaseId,
    'registryVersion': registry['registryVersion'],
    'protocolData': <String, Object?>{
      'path': 'protocol.generated.js',
      'sha256': dataSha,
    },
    'scripts': scriptEntries,
    'indexHtml': <String, Object?>{
      'path': 'index.html',
      'sha256': _sha256Bytes(indexFile.readAsBytesSync()),
      'scriptSrcs': sortedSrcs,
    },
  };
  return _canonicalJson(manifest);
}

_ReleaseFiles _buildReleaseFiles(
  Map<String, Object?> registry,
  List<int> registryBytes,
  _ComputedResources resources,
  _DomainData domain,
) {
  final draftsBySignature = <String, _ResourceDraft>{};
  for (final draft in resources.drafts) {
    draftsBySignature[_resourceSignature(
          draft.category,
          draft.scope,
          draft.implementation,
          draft.digest,
        )] =
        draft;
  }
  final dependencyResources = <String, Object?>{};
  final manifestResources = <Map<String, Object?>>[];
  for (final raw in _asList(registry['resources'], 'resources')) {
    final entry = _asMap(raw, 'resources[]');
    final id = _asString(entry['id'], 'resource.id');
    final scope = _asStringMap(entry['scope'], '$id.scope');
    final implementation = _asStringMap(
      entry['implementation'],
      '$id.implementation',
    );
    final digest = _asString(entry['digest'], '$id.digest');
    final signature = _resourceSignature(
      _asString(entry['category'], '$id.category'),
      scope,
      implementation,
      digest,
    );
    final draft = draftsBySignature[signature];
    if (draft == null) {
      throw _Failure(<String>['resource $id has no computed dependency list']);
    }
    final lines = draft.dependencyHashes.keys
        .toList(growable: false)
        .sortedUtf8()
        .map((path) => '$path\t${draft.dependencyHashes[path]}')
        .toList(growable: false);
    dependencyResources[id] = lines;
    manifestResources.add(<String, Object?>{
      'id': id,
      'category': entry['category'],
      'scope': entry['scope'],
      'implementation': entry['implementation'],
      'digest': entry['digest'],
      'status': entry['status'],
      'dependencyCount': lines.length,
    });
  }
  manifestResources.sort((a, b) => _compareUtf8('${a['id']}', '${b['id']}'));
  final sortedDeps = <String, Object?>{};
  final depIds = dependencyResources.keys.toList(growable: false)..sortedUtf8();
  for (final id in depIds) {
    sortedDeps[id] = dependencyResources[id];
  }
  final dependenciesJson = _canonicalJson(<String, Object?>{
    'releaseId': _releaseId,
    'hashAlgorithm': 'sha256',
    'resources': sortedDeps,
  });

  final profiles = _asMap(registry['behaviorProfiles'], 'behaviorProfiles');
  final ruleProfile = _asMap(profiles['rules'], 'behaviorProfiles.rules');
  final ruleSources = <String, Object?>{};
  for (final contest in domain.contests) {
    final entry = _asMap(ruleProfile[contest], 'rules.$contest');
    ruleSources[contest] = _auditFileList(
      _asList(
        entry['sourceDependencies'],
        '$contest.sourceDependencies',
      ).map((item) => '$item').toList(growable: false),
    );
  }
  final poolProfile = _asMap(profiles['pool'], 'behaviorProfiles.pool');
  final audioProfile = _asMap(profiles['audio'], 'behaviorProfiles.audio');
  final difficultyProfile = _asMap(
    profiles['difficulty'],
    'behaviorProfiles.difficulty',
  );
  final sourceAudit = <String, Object?>{
    'pool': _auditFileList(
      _asList(
        poolProfile['sourceDependencies'],
        'pool.sourceDependencies',
      ).map((item) => '$item').toList(growable: false),
    ),
    'audio': _auditFileList(
      _asList(
        audioProfile['sourceDependencies'],
        'audio.sourceDependencies',
      ).map((item) => '$item').toList(growable: false),
    ),
    'difficulty': _auditFileList(
      _asList(
        difficultyProfile['sourceDependencies'],
        'difficulty.sourceDependencies',
      ).map((item) => '$item').toList(growable: false),
    ),
    'assets': _assetsAudit(registry, resources),
  };
  final vectors = _asMap(registry['vectors'], 'vectors');
  final manifest = <String, Object?>{
    'releaseSchema': 1,
    'releaseId': _releaseId,
    'registryVersion': registry['registryVersion'],
    'registryDigest': _sha256Bytes(registryBytes),
    'dependencies': <String, Object?>{
      'path': _releaseDependenciesPath,
      'sha256': _sha256Text(dependenciesJson),
    },
    'resources': manifestResources,
    'ruleSources': ruleSources,
    'sourceAudit': sourceAudit,
    'vectors': _sortJsonValue(<String, Object?>{
      'environmentSet': vectors['environmentSet'],
      'files': vectors['files'],
    }),
    'legacy': registry['legacy'],
  };
  return _ReleaseFiles(
    manifest: _canonicalJson(manifest),
    dependencies: dependenciesJson,
  );
}

List<Map<String, Object?>> _auditFileList(List<String> paths) {
  final sorted = paths.toSet().toList(growable: false)..sortedUtf8();
  return <Map<String, Object?>>[
    for (final path in sorted)
      <String, Object?>{
        'path': path,
        'sha256': _sha256Bytes(File(path).readAsBytesSync()),
      },
  ];
}

Map<String, Object?> _assetsAudit(
  Map<String, Object?> registry,
  _ComputedResources resources,
) {
  final sourceInputs = _asMap(registry['sourceInputs'], 'sourceInputs');
  final tree = _voiceTree();
  final voicePaths = <String>[];
  for (final dir in tree.values) {
    dir.values.forEach(voicePaths.addAll);
  }
  voicePaths.sort(_compareUtf8);
  final voiceBuffer = StringBuffer();
  for (final path in voicePaths) {
    final bytes = File('assets/$path').readAsBytesSync();
    voiceBuffer
      ..write(path)
      ..write('\t')
      ..write(_sha256Bytes(bytes))
      ..write('\n');
  }
  return <String, Object?>{
    'assetsCommit': sourceInputs['assetsSubmoduleCommit'],
    'callsigns': <String, Object?>{
      'path': 'assets/callsign/callsigns.txt',
      'sha256': sourceInputs['callsignsSha256'],
      'poolRows': resources.poolRowCount,
      'excludedPoolRows': resources.excludedPoolCount,
    },
    'voice': <String, Object?>{
      'path': 'assets/voice',
      'files': voicePaths.length,
      'treeSha256': _sha256Text(voiceBuffer.toString()),
    },
    'dxcc': <String, Object?>{
      'path': 'lib/dxcc/generated/prefix_data.g.dart',
      'sha256': _sha256Bytes(
        File('lib/dxcc/generated/prefix_data.g.dart').readAsBytesSync(),
      ),
      'dataVersion': sourceInputs['dxccBundledDataVersion'],
    },
  };
}
