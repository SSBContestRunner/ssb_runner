import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

Future<void> main(List<String> args) async {
  final keyId = args.isEmpty ? 'ssb-update-2026' : args.first;
  final random = Random.secure();
  final seed = Uint8List.fromList(
    List<int>.generate(32, (_) => random.nextInt(256)),
  );
  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPairFromSeed(seed);
  final publicKey = await keyPair.extractPublicKey();
  stdout
    ..writeln('keyId: $keyId')
    ..writeln('publicKey (Base64): ${base64Encode(publicKey.bytes)}')
    ..writeln('seed (UPDATE_SIGNING_KEY, Base64): ${base64Encode(seed)}')
    ..writeln(
      'Store the seed as a protected secret and offline backup; '
      'never commit it.',
    );
}
