import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';

void main() {
  group('LeaderboardCredentials', () {
    test('round-trips credentials without a token', () {
      const credentials = LeaderboardCredentials(
        playerId: 'pl_player',
        publicId: 'pb_public',
      );

      final decoded = LeaderboardCredentials.tryDecode(credentials.encode());

      expect(decoded, isNotNull);
      expect(decoded!.playerId, 'pl_player');
      expect(decoded.publicId, 'pb_public');
      expect(decoded.token, isNull);
      expect(
        (jsonDecode(credentials.encode()) as Map<String, Object?>).keys,
        isNot(contains('token')),
      );
    });

    test('round-trips credentials with a desktop bearer token', () {
      const credentials = LeaderboardCredentials(
        playerId: 'pl_player',
        publicId: 'pb_public',
        token: 'bearer-token',
      );

      final encoded = credentials.encode();
      final decoded = LeaderboardCredentials.tryDecode(encoded);

      expect(decoded, isNotNull);
      expect(decoded!.playerId, 'pl_player');
      expect(decoded.publicId, 'pb_public');
      expect(decoded.token, 'bearer-token');
      expect(jsonDecode(encoded), <String, Object?>{
        'playerId': 'pl_player',
        'publicId': 'pb_public',
        'token': 'bearer-token',
      });
    });

    test('accepts an explicit null token', () {
      final decoded = LeaderboardCredentials.tryDecode(
        '{"playerId":"pl_player","publicId":"pb_public","token":null}',
      );

      expect(decoded, isNotNull);
      expect(decoded!.token, isNull);
    });

    test('rejects malformed and non-object json', () {
      expect(LeaderboardCredentials.tryDecode('{'), isNull);
      expect(LeaderboardCredentials.tryDecode('[]'), isNull);
      expect(LeaderboardCredentials.tryDecode('1'), isNull);
      expect(LeaderboardCredentials.tryDecode('null'), isNull);
      expect(LeaderboardCredentials.tryDecode(''), isNull);
    });

    test('rejects missing, empty, mistyped or unknown fields', () {
      for (final raw in <String>[
        '{"publicId":"pb_public"}',
        '{"playerId":"pl_player"}',
        '{"playerId":"","publicId":"pb_public"}',
        '{"playerId":1,"publicId":"pb_public"}',
        '{"playerId":"pl_player","publicId":""}',
        '{"playerId":"pl_player","publicId":2}',
        '{"playerId":"pl_player","publicId":"pb_public","token":5}',
        '{"playerId":"pl_player","publicId":"pb_public","token":""}',
        '{"playerId":"pl_player","publicId":"pb_public","recoveryCode":"x"}',
      ]) {
        expect(
          LeaderboardCredentials.tryDecode(raw),
          isNull,
          reason: 'should reject $raw',
        );
      }
    });
  });

  group('LeaderboardCredentialStoreUnavailable', () {
    test('exposes a translation-free message', () {
      const defaultError = LeaderboardCredentialStoreUnavailable();
      expect(defaultError.message, 'secure credential storage unavailable');
      expect(defaultError.toString(), contains('secure credential storage'));

      const custom = LeaderboardCredentialStoreUnavailable('keychain locked');
      expect(custom.toString(), contains('keychain locked'));
    });
  });
}
