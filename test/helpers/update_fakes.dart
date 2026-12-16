import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:ssb_runner/update/update.dart';

const String testSeedBase64 = 'MRzID3KRhCPnM14QPme/N8ZSKkMSLOijZ5wiY1R07bw=';

class FakeReply {
  const new({
    this.statusCode = 200,
    this.body = const [],
    this.headers = const {},
    this.chunks,
    this.failure,
    this.delay,
    this.stream,
  });

  final int statusCode;
  final List<int> body;
  final Map<String, String> headers;
  final List<List<int>>? chunks;
  final UpdateFailure? failure;
  final Duration? delay;
  final Stream<List<int>>? stream;
}

class FakeUpdateTransport implements UpdateTransport {
  final Map<String, FakeReply> replies = {};
  final List<Uri> requests = [];
  final List<Map<String, String>> requestHeaders = [];
  bool closed = false;
  int active = 0;
  int maxActive = 0;

  void reply(
    Uri uri, {
    int statusCode = 200,
    List<int> body = const [],
    Map<String, String> headers = const {},
    List<List<int>>? chunks,
    UpdateFailure? failure,
    Duration? delay,
    Stream<List<int>>? stream,
  }) {
    replies[uri.toString()] = FakeReply(
      statusCode: statusCode,
      body: body,
      headers: headers,
      chunks: chunks,
      failure: failure,
      delay: delay,
      stream: stream,
    );
  }

  int countWhere(bool Function(Uri uri) test) => requests.where(test).length;

  @override
  Future<UpdateHttpResponse> send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    requests.add(uri);
    requestHeaders.add(headers);
    active++;
    if (active > maxActive) {
      maxActive = active;
    }
    try {
      final reply = replies[uri.toString()];
      if (reply?.delay != null) {
        await Future<void>.delayed(reply!.delay!);
      }
      if (reply == null) {
        return const UpdateHttpResponse(
          statusCode: 404,
          headers: {},
          stream: Stream.empty(),
        );
      }
      if (reply.failure != null) {
        throw UpdateException(reply.failure!);
      }
      final parts = reply.chunks ?? [reply.body];
      return UpdateHttpResponse(
        statusCode: reply.statusCode,
        headers: reply.headers,
        stream: reply.stream ?? Stream.fromIterable(parts),
      );
    } finally {
      active--;
    }
  }

  @override
  void close() => closed = true;
}

class MemorySink implements UpdateFileSink {
  new(this._onWrite);

  final void Function(List<int> chunk) _onWrite;
  bool _closed = false;

  @override
  Future<void> write(List<int> chunk) async {
    if (_closed) {
      throw StateError('sink closed');
    }
    _onWrite(chunk);
  }

  @override
  Future<void> close() async => _closed = true;
}

class MemoryFileStore implements UpdateFileStore {
  final Map<String, List<int>> files = {};
  bool failWrites = false;
  bool failDeletes = false;

  @override
  String absolutePath(String relativePath) => '/memory/$relativePath';

  @override
  Future<int> length(String relativePath) async =>
      files[relativePath]?.length ?? 0;

  @override
  Future<String?> readText(String relativePath) async {
    final bytes = files[relativePath];
    return bytes == null ? null : utf8.decode(bytes);
  }

  @override
  Future<void> writeTextAtomic(String relativePath, String content) async {
    if (failWrites) {
      throw const UpdateException(UpdateFailure.disk);
    }
    files[relativePath] = utf8.encode(content);
  }

  @override
  Future<UpdateFileSink> openWrite(
    String relativePath, {
    required bool append,
  }) async {
    if (failWrites) {
      throw const UpdateException(UpdateFailure.disk);
    }
    final buffer = append
        ? [...(files[relativePath] ?? const <int>[])]
        : <int>[];
    files[relativePath] = buffer;
    return MemorySink(buffer.addAll);
  }

  @override
  Future<Stream<List<int>>> openRead(String relativePath) async {
    final bytes = files[relativePath];
    if (bytes == null) {
      throw StateError('missing $relativePath');
    }
    return Stream<List<int>>.value(List<int>.of(bytes));
  }

  @override
  Future<void> rename(String fromRelative, String toRelative) async {
    final bytes = files.remove(fromRelative);
    if (bytes == null) {
      throw StateError('missing $fromRelative');
    }
    files[toRelative] = bytes;
  }

  @override
  Future<void> delete(String relativePath) async {
    if (failDeletes) {
      throw const UpdateException(UpdateFailure.disk);
    }
    files.remove(relativePath);
  }
}

class FakeHostActions implements UpdateHostActions {
  bool openReleaseResult = true;
  bool revealResult = true;
  bool openInstallerResult = true;
  String? stagedPath = '/staged/app.AppImage';
  bool runDetachedResult = true;
  final List<Uri> openedReleases = [];
  final List<String> revealed = [];
  final List<String> openedInstallers = [];
  final List<List<String>> commands = [];
  final List<({String sourcePath, String targetPath})> staged = [];
  int exitCalls = 0;

  @override
  int get processId => 4242;

  @override
  Future<bool> openReleasePage(Uri uri) async {
    openedReleases.add(uri);
    return openReleaseResult;
  }

  @override
  Future<bool> revealFile(String path) async {
    revealed.add(path);
    return revealResult;
  }

  @override
  Future<bool> openInstaller(String path) async {
    openedInstallers.add(path);
    return openInstallerResult;
  }

  @override
  Future<String?> stageAppImage({
    required String sourcePath,
    required String targetPath,
  }) async {
    staged.add((sourcePath: sourcePath, targetPath: targetPath));
    return stagedPath;
  }

  @override
  Future<bool> runDetached(List<String> command) async {
    commands.add(command);
    return runDetachedResult;
  }

  @override
  Future<void> requestAppExit() async {
    exitCalls++;
  }
}

class SignedUpdate {
  const new({
    required this.candidate,
    required this.manifest,
    required this.manifestBytes,
    required this.signatureBytes,
    required this.assetBytes,
    required this.trustedKey,
  });

  final UpdateCandidate candidate;
  final UpdateManifest manifest;
  final Uint8List manifestBytes;
  final Uint8List signatureBytes;
  final Map<String, List<int>> assetBytes;
  final TrustedUpdateKey trustedKey;
}

Future<TrustedUpdateKey> trustedKeyForSeed({
  String seedBase64 = testSeedBase64,
  String keyId = 'test-key',
}) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(base64Decode(seedBase64));
  final publicKey = await keyPair.extractPublicKey();
  return TrustedUpdateKey(
    keyId: keyId,
    publicKeyBase64: base64Encode(publicKey.bytes),
  );
}

Future<SignedUpdate> buildSignedUpdate({
  String tag = 'v0.5.0',
  String version = '0.5.0',
  int buildNumber = 500001,
  String seedBase64 = testSeedBase64,
  String keyId = 'test-key',
  Map<String, List<int>>? assetBytes,
  int? manifestBuildOverride,
}) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(base64Decode(seedBase64));
  final publicKey = await keyPair.extractPublicKey();
  final trustedKey = TrustedUpdateKey(
    keyId: keyId,
    publicKeyBase64: base64Encode(publicKey.bytes),
  );
  final prerelease = tag.contains('-');
  final bytesByKey = <String, List<int>>{};
  final assets = <Map<String, Object?>>[];
  for (final rule in updateAssetRules) {
    final name = expectedAssetName(
      version: version,
      buildNumber: buildNumber,
      key: rule.key,
    );
    final bytes =
        assetBytes?[name] ??
        utf8.encode('package-${rule.key.kind.id}-$buildNumber');
    bytesByKey[name] = bytes;
    assets.add({
      'platform': rule.key.platform.id,
      'arch': rule.key.arch.id,
      'kind': rule.key.kind.id,
      'name': name,
      'size': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
    });
  }
  final map = <String, Object?>{
    'schemaVersion': 1,
    'keyId': keyId,
    'repository': updateRepository,
    'tag': tag,
    'version': version,
    'buildNumber': manifestBuildOverride ?? buildNumber,
    'prerelease': prerelease,
    'assets': assets,
  };
  final manifestBytes = Uint8List.fromList(utf8.encode(jsonEncode(map)));
  final signature = await Ed25519().sign(manifestBytes, keyPair: keyPair);
  final signatureBytes = Uint8List.fromList(signature.bytes);
  final manifest = parseUpdateManifest(manifestBytes);
  final candidate = UpdateCandidate(
    manifest: manifest,
    manifestBytes: manifestBytes,
    manifestSha256: sha256.convert(manifestBytes).toString(),
    signatureBytes: signatureBytes,
  );
  return SignedUpdate(
    candidate: candidate,
    manifest: manifest,
    manifestBytes: manifestBytes,
    signatureBytes: signatureBytes,
    assetBytes: bytesByKey,
    trustedKey: trustedKey,
  );
}

void registerRelease(
  FakeUpdateTransport transport,
  SignedUpdate update, {
  Duration? manifestDelay,
  int manifestStatus = 200,
}) {
  transport
    ..reply(
      updateManifestUri(update.manifest.tag),
      statusCode: manifestStatus,
      body: update.manifestBytes,
      delay: manifestDelay,
    )
    ..reply(
      updateSignatureUri(update.manifest.tag),
      body: utf8.encode('${base64Encode(update.signatureBytes)}\n'),
    );
  for (final entry in update.assetBytes.entries) {
    transport.reply(
      updateReleaseAssetUri(update.manifest.tag, entry.key),
      body: entry.value,
    );
  }
}

const String sampleAtom = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.5.0-alpha02</id>
    <link rel="alternate" type="text/html" href="https://github.com/SSBContestRunner/ssb_runner/releases/tag/v0.5.0-alpha02"/>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.5.0</id>
    <link rel="alternate" type="text/html" href="https://github.com/SSBContestRunner/ssb_runner/releases/tag/v0.5.0"/>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.3.0-alpha-04</id>
    <link rel="alternate" href="https://github.com/SSBContestRunner/ssb_runner/releases/tag/v0.3.0-alpha-04"/>
  </entry>
</feed>
''';
