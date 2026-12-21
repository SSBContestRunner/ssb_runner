import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

import 'leaderboard_test_support.dart';

Future<LeaderboardTestHarness> _harness({bool web = false}) async {
  final harness = await createHarness(web: web);
  addTearDown(harness.dispose);
  return harness;
}

LeaderboardApiFailure _failure({int status = 400, String code = 'bad'}) =>
    LeaderboardApiFailure(statusCode: status, code: code);

void main() {
  group('refresh', () {
    test('initial state is unloaded', () async {
      final h = await _harness();
      expect(h.accountState.status, LeaderboardAccountStatus.initial);
      expect(h.accountState.me, isNull);
      expect(h.accountState.consentAccepted, isFalse);
      expect(h.accountState.consentRequired, isFalse);
      expect(h.accountState.hasRecoveryInfo, isFalse);
      expect(h.accountState.restrictedByDeletion, isFalse);
    });

    test('native without stored credentials is signed out', () async {
      final h = await _harness();
      await h.account.refresh();
      expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
      expect(h.accountState.me, isNull);
      expect(h.api.calls, isEmpty);
    });

    test('native with credentials missing token is signed out', () async {
      final h = await _harness();
      h.store.credentials = const LeaderboardCredentials(
        playerId: 'pl_1',
        publicId: 'pb_1',
      );
      await h.account.refresh();
      expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
      expect(h.api.calls, isEmpty);
    });

    test('native secure store unavailable surfaces a client failure', () async {
      final h = await _harness();
      h.store.readUnavailable = true;
      await h.account.refresh();
      expect(h.accountState.status, LeaderboardAccountStatus.unavailable);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.credentialStorageUnavailable,
      );
    });

    test(
      'missing native endpoint makes refresh unavailable without store access',
      () async {
        simulateUnconfiguredNativeEndpoint();
        final h = await createHarness(unconfiguredEndpoint: true);
        addTearDown(h.dispose);
        h.store.credentials = const LeaderboardCredentials(
          playerId: 'pl_1',
          publicId: 'pb_1',
          token: 'tok_1',
        );
        expect(h.container.read(leaderboardEndpointProvider), isNull);

        await h.account.refresh();

        expect(h.accountState.status, LeaderboardAccountStatus.unavailable);
        expect(
          h.accountState.failure?.client,
          LeaderboardClientFailure.endpointNotConfigured,
        );
        expect(h.accountState.failure?.api, isNull);
        expect(h.accountState.snapshot.me, isNull);
        expect(h.store.readCalls, 0);
        expect(h.store.saveCalls, 0);
        expect(h.store.clearCalls, 0);
        expect(h.api.calls, isEmpty);
      },
    );

    test('real client with a null endpoint maps account failures', () async {
      final client = LeaderboardApiClient(
        http: FakeTransport(),
        endpoint: null,
      );
      final h = await createHarness(apiOverride: client);
      addTearDown(h.dispose);
      seedNativeCredentials(h.store);

      await h.account.refresh();

      expect(h.accountState.status, LeaderboardAccountStatus.unavailable);
      final failure = h.accountState.failure?.api;
      expect(failure, isNotNull);
      expect(failure!.isEndpointNotConfigured, isTrue);
      expect(failure.statusCode, 0);
      expect(failure.code, LeaderboardErrorCodes.endpointNotConfigured);
      expect(h.accountState.failure?.client, isNull);

      final ok = await h.account.register(callsign: 'JA1ABC');
      expect(ok, isFalse);
      expect(h.accountState.failure?.api?.isEndpointNotConfigured, isTrue);
      expect(h.store.saveCalls, 0);
    });

    test('native signed in loads profile, quota and ticket', () async {
      final h = await _harness();
      final ticket = testTicket();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe(
        quotaUsed: 1,
        currentTicket: testTicketJson(
          testPack(),
          overrides: {'status': 'open', 'startedAt': null},
        ),
      );
      await h.account.refresh();
      expect(h.accountState.status, LeaderboardAccountStatus.signedIn);
      expect(h.accountState.isSignedIn, isTrue);
      expect(
        h.accountState.me?.publicId,
        'pb_0123456789abcdef0123456789abcdef',
      );
      expect(h.accountState.quota?.remaining, 2);
      expect(h.accountState.currentTicket?.ticketId, ticket.ticketId);
      expect(h.accountState.consentAccepted, isTrue);
      expect(h.accountState.consentRequired, isFalse);
      expect(h.accountState.failure, isNull);
    });

    test('refresh keeps pending deletion flags from local state', () async {
      final h = await _harness();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
        status: 'pending_deletion',
        purgeAfter: 99,
      );
      await h.account.refresh();
      await h.account.deleteMe('code');
      await h.account.refresh();
      expect(h.accountState.pendingDeletion, isTrue);
      expect(h.accountState.purgeAfter, 99);
      expect(h.accountState.restrictedByDeletion, isTrue);
    });

    test(
      'web refresh uses cookie session and handles 401 and offline',
      () async {
        final h = await _harness(web: true);
        h.api.getMeHandler = () async => _meWithTicket();
        await h.account.refresh();
        expect(h.accountState.status, LeaderboardAccountStatus.signedIn);
        expect(h.api.calls.single, 'getMe');
        expect(h.store.saveCalls, 0);

        h.api.getMeHandler = () async =>
            throw _failure(status: 401, code: 'unauthorized');
        await h.account.refresh();
        expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
        expect(h.accountState.me, isNull);
        expect(h.accountState.failure?.code, 'unauthorized');

        h.api.getMeHandler = () async =>
            throw _failure(status: 503, code: 'down');
        await h.account.refresh();
        expect(h.accountState.status, LeaderboardAccountStatus.unavailable);
        expect(h.accountState.failure?.code, 'down');
      },
    );

    test(
      'native unauthorized refresh signs out but keeps stored token',
      () async {
        final h = await _harness();
        seedNativeCredentials(h.store);
        h.api.getMeHandler = () async =>
            throw _failure(status: 401, code: 'unauthorized');
        await h.account.refresh();
        expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
        expect(h.store.credentials, isNotNull);
        expect(h.accountState.failure?.isUnauthorized, isTrue);
      },
    );

    test('disposed controller ignores a late profile response', () async {
      final h = await createHarness();
      final completer = Completer<LeaderboardMe>();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () => completer.future;
      final pending = h.account.refresh();
      await Future<void>.delayed(Duration.zero);
      h.container.dispose();
      completer.complete(testMe());
      await pending;
      expect(completer.isCompleted, isTrue);
      await h.database.close();
    });
  });

  group('register and recover', () {
    test(
      'native register solves PoW, stores token and exposes recovery',
      () async {
        final h = await _harness();
        h.api.fetchChallengeHandler = (purpose) async =>
            const LeaderboardChallenge(
              challenge: 'chal',
              expiresAt: 10,
              difficultyBits: 0,
            );
        h.api.registerHandler = (request) async => const LeaderboardAuthResult(
          playerId: 'pl_new',
          publicId: 'pb_new',
          recoveryCode: 'rec-new',
          token: 'tok-new',
        );
        h.api.getMeHandler = () async => testMe(consentVersion: null);
        final ok = await h.account.register(
          callsign: 'JA1ABC',
          purpose: 'claim',
          turnstileToken: 'ts',
        );
        expect(ok, isTrue);
        expect(
          h.api.calls,
          containsAllInOrder(<String>['fetchChallenge', 'register', 'getMe']),
        );
        final request = h.api.registerRequests.single;
        expect(request.callsign, 'JA1ABC');
        expect(request.challenge, 'chal');
        expect(request.powNonce, '0');
        expect(request.options.purpose, 'claim');
        expect(request.options.turnstileToken, 'ts');
        expect(h.store.credentials?.playerId, 'pl_new');
        expect(h.store.credentials?.token, 'tok-new');
        expect(h.accountState.status, LeaderboardAccountStatus.signedIn);
        expect(h.accountState.consentRequired, isTrue);
        expect(h.accountState.recoveryInfo?.playerId, 'pl_new');
        expect(h.accountState.recoveryInfo?.recoveryCode, 'rec-new');
        expect(h.account.knownPlayerId, 'pl_new');
        h.account.acknowledgeRecoveryInfo();
        expect(h.accountState.recoveryInfo, isNull);
        expect(h.accountState.hasRecoveryInfo, isFalse);
        h.account.consumeRecoveryInfo();
        expect(h.accountState.recoveryInfo, isNull);
      },
    );

    test('web register never stores a token', () async {
      final h = await _harness(web: true);
      h.api.fetchChallengeHandler = (_) async => const LeaderboardChallenge(
        challenge: 'chal',
        expiresAt: 10,
        difficultyBits: 0,
      );
      h.api.registerHandler = (_) async => const LeaderboardAuthResult(
        playerId: 'pl_new',
        publicId: 'pb_new',
        recoveryCode: 'rec-new',
        token: 'should-not-store',
      );
      h.api.getMeHandler = () async => testMe();
      final ok = await h.account.register(callsign: 'JA1ABC');
      expect(ok, isTrue);
      expect(h.store.saveCalls, 0);
      expect(h.store.credentials, isNull);
      expect(h.accountState.recoveryInfo?.playerId, 'pl_new');
      expect(h.accountState.status, LeaderboardAccountStatus.signedIn);
    });

    test('register refuses to overwrite an existing identity', () async {
      final h = await _harness(web: true);
      h.api.getMeHandler = () async => testMe();
      await h.account.refresh();
      final ok = await h.account.register(callsign: 'JA1ABC');
      expect(ok, isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.alreadySignedIn,
      );
      expect(h.api.calls, ['getMe']);
    });

    test(
      'PoW failure surfaces proofOfWorkFailed without calling register',
      () async {
        final h = await _harness();
        h.api.fetchChallengeHandler = (_) async => const LeaderboardChallenge(
          challenge: 'chal',
          expiresAt: 10,
          difficultyBits: 300,
        );
        final ok = await h.account.register(callsign: 'JA1ABC');
        expect(ok, isFalse);
        expect(
          h.accountState.failure?.client,
          LeaderboardClientFailure.proofOfWorkFailed,
        );
        expect(h.accountState.failure?.detail, 'invalidDifficulty');
        expect(h.api.calls, ['fetchChallenge']);
      },
    );

    test('API failure during register is recorded', () async {
      final h = await _harness(web: true);
      h.api.fetchChallengeHandler = (_) async =>
          throw _failure(status: 429, code: 'rate_limited');
      final ok = await h.account.register(callsign: 'JA1ABC');
      expect(ok, isFalse);
      expect(h.accountState.failure?.code, 'rate_limited');
      expect(h.accountState.status, LeaderboardAccountStatus.initial);
    });

    test(
      'native register missing token exposes recovery and fails closed',
      () async {
        final h = await _harness();
        h.api.fetchChallengeHandler = (_) async => const LeaderboardChallenge(
          challenge: 'chal',
          expiresAt: 10,
          difficultyBits: 0,
        );
        h.api.registerHandler = (_) async => const LeaderboardAuthResult(
          playerId: 'pl_new',
          publicId: 'pb_new',
          recoveryCode: 'rec-new',
        );
        final ok = await h.account.register(callsign: 'JA1ABC');
        expect(ok, isFalse);
        expect(
          h.accountState.failure?.client,
          LeaderboardClientFailure.missingSessionToken,
        );
        expect(h.accountState.status, LeaderboardAccountStatus.unavailable);
        expect(h.accountState.recoveryInfo?.recoveryCode, 'rec-new');
        expect(h.store.credentials, isNull);
      },
    );

    test(
      'native storage failure keeps recovery info and does not sign in',
      () async {
        final h = await _harness();
        h.store.saveUnavailable = true;
        h.api.fetchChallengeHandler = (_) async => const LeaderboardChallenge(
          challenge: 'chal',
          expiresAt: 10,
          difficultyBits: 0,
        );
        h.api.registerHandler = (_) async => const LeaderboardAuthResult(
          playerId: 'pl_new',
          publicId: 'pb_new',
          recoveryCode: 'rec-new',
          token: 'tok',
        );
        final ok = await h.account.register(callsign: 'JA1ABC');
        expect(ok, isFalse);
        expect(
          h.accountState.failure?.client,
          LeaderboardClientFailure.credentialStorageUnavailable,
        );
        expect(h.accountState.recoveryInfo?.playerId, 'pl_new');
        expect(h.store.credentials, isNull);
      },
    );

    test(
      'profile failure after register preserves one-time recovery info',
      () async {
        final h = await _harness(web: true);
        h.api.fetchChallengeHandler = (_) async => const LeaderboardChallenge(
          challenge: 'chal',
          expiresAt: 10,
          difficultyBits: 0,
        );
        h.api.registerHandler = (_) async => const LeaderboardAuthResult(
          playerId: 'pl_new',
          publicId: 'pb_new',
          recoveryCode: 'rec-new',
        );
        h.api.getMeHandler = () async =>
            throw _failure(status: 401, code: 'unauthorized');
        final ok = await h.account.register(callsign: 'JA1ABC');
        expect(ok, isFalse);
        expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
        expect(h.accountState.recoveryInfo?.recoveryCode, 'rec-new');
      },
    );

    test(
      'recover replaces credentials and returns new recovery info',
      () async {
        final h = await _harness();
        seedNativeCredentials(h.store);
        h.api.recoverHandler = (playerId, code) async =>
            const LeaderboardAuthResult(
              playerId: 'pl_1',
              publicId: 'pb_1',
              recoveryCode: 'rec-2',
              token: 'tok-2',
            );
        h.api.getMeHandler = () async => testMe();
        final ok = await h.account.recover(
          playerId: 'pl_1',
          recoveryCode: 'rec-1',
        );
        expect(ok, isTrue);
        expect(h.store.credentials?.token, 'tok-2');
        expect(h.store.credentials?.encode().contains('rec-'), isFalse);
        expect(h.accountState.recoveryInfo?.recoveryCode, 'rec-2');
      },
    );

    test('recover API failure records the problem', () async {
      final h = await _harness(web: true);
      h.api.recoverHandler = (_, _) async =>
          throw _failure(status: 403, code: 'invalid_credentials');
      final ok = await h.account.recover(playerId: 'pl_1', recoveryCode: 'bad');
      expect(ok, isFalse);
      expect(h.accountState.failure?.code, 'invalid_credentials');
    });
  });

  group('consent', () {
    test('requires a signed-in non-pending account', () async {
      final h = await _harness();
      expect(await h.account.acceptConsent(), isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.notSignedIn,
      );

      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe(consentVersion: null);
      await h.account.refresh();
      expect(h.accountState.consentRequired, isTrue);
      h.api.acceptConsentHandler = (version) async =>
          LeaderboardConsent(consentVersion: version, consentedAt: 55);
      expect(await h.account.acceptConsent(), isTrue);
      expect(h.accountState.me?.consentVersion, kConsentVersion);
      expect(h.accountState.me?.consentedAt, 55);
      expect(h.accountState.consentRequired, isFalse);
    });

    test(
      'blocks consent while pending deletion and maps API failures',
      () async {
        final h = await _harness();
        seedNativeCredentials(h.store);
        h.api.getMeHandler = () async => testMe();
        await h.account.refresh();
        h.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
          status: 'pending_deletion',
          purgeAfter: 1,
        );
        await h.account.deleteMe('code');
        expect(await h.account.acceptConsent(), isFalse);
        expect(
          h.accountState.failure?.client,
          LeaderboardClientFailure.pendingDeletionRestricted,
        );

        h.api.getMeHandler = () async => testMe();
        await h.account.refresh();
        h.account.accountState = LeaderboardAccountState(
          status: LeaderboardAccountStatus.signedIn,
          snapshot: LeaderboardAccountSnapshot(me: testMe()),
        );
        h.api.acceptConsentHandler = (_) async =>
            throw _failure(status: 403, code: 'account_pending_deletion');
        expect(await h.account.acceptConsent(), isFalse);
        expect(h.accountState.pendingDeletion, isTrue);

        h.account.accountState = LeaderboardAccountState(
          status: LeaderboardAccountStatus.signedIn,
          snapshot: LeaderboardAccountSnapshot(me: testMe()),
        );
        h.api.acceptConsentHandler = (_) async => const LeaderboardConsent(
          consentVersion: kConsentVersion,
          consentedAt: 5,
        );
        expect(await h.account.acceptConsent(), isTrue);
      },
    );
  });

  group('credentials and logout', () {
    test('rotateToken requires session and updates native token', () async {
      final h = await _harness();
      expect(await h.account.rotateToken(), isFalse);
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.rotateTokenHandler = () async =>
          const LeaderboardTokenRefresh(token: 'rotated', tokenExpiresAt: 777);
      await h.account.refresh();
      expect(await h.account.rotateToken(), isTrue);
      expect(h.store.credentials?.token, 'rotated');
      expect(
        h.store.credentials?.playerId,
        'pl_0123456789abcdef0123456789abcdef',
      );
      expect(h.accountState.me?.tokenExpiresAt, 777);
    });

    test('rotateToken web response and error branches', () async {
      final h = await _harness(web: true);
      h.api.getMeHandler = () async => testMe();
      h.api.rotateTokenHandler = () async =>
          const LeaderboardTokenRefresh(tokenExpiresAt: 888);
      await h.account.refresh();
      expect(await h.account.rotateToken(), isTrue);
      expect(h.accountState.me?.tokenExpiresAt, 888);
      expect(h.store.saveCalls, 0);

      h.api.rotateTokenHandler = () async =>
          throw _failure(status: 401, code: 'unauthorized');
      expect(await h.account.rotateToken(), isFalse);
      expect(h.accountState.status, LeaderboardAccountStatus.signedOut);

      h.api.getMeHandler = () async => testMe();
      await h.account.refresh();
      h.api.rotateTokenHandler = () async =>
          throw _failure(status: 503, code: 'down');
      expect(await h.account.rotateToken(), isFalse);
      expect(h.accountState.failure?.code, 'down');
    });

    test('native rotation without token or storage fails closed', () async {
      final h = await _harness();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.rotateTokenHandler = () async =>
          const LeaderboardTokenRefresh(tokenExpiresAt: 10);
      await h.account.refresh();
      expect(await h.account.rotateToken(), isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.missingSessionToken,
      );

      h.api.rotateTokenHandler = () async =>
          const LeaderboardTokenRefresh(token: 'new', tokenExpiresAt: 10);
      h.store.saveUnavailable = true;
      expect(await h.account.rotateToken(), isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.credentialStorageUnavailable,
      );
    });

    test('revokeToken clears native credentials and signs out', () async {
      final h = await _harness();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.revokeTokenHandler = () async =>
          const LeaderboardRevokeResult(revoked: true);
      await h.account.refresh();
      expect(await h.account.revokeToken(), isTrue);
      expect(h.store.credentials, isNull);
      expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
      expect(h.accountState.me, isNull);
      expect(h.account.knownPlayerId, isNull);
    });

    test('revokeToken web clears state without touching the vault', () async {
      final h = await _harness(web: true);
      h.api.getMeHandler = () async => testMe();
      h.api.revokeTokenHandler = () async =>
          const LeaderboardRevokeResult(revoked: true);
      await h.account.refresh();
      expect(await h.account.revokeToken(), isTrue);
      expect(h.store.clearCalls, 0);
      expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
    });

    test('revokeToken 401 clears locally and keeps failure', () async {
      final h = await _harness();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.revokeTokenHandler = () async =>
          throw _failure(status: 401, code: 'unauthorized');
      await h.account.refresh();
      expect(await h.account.revokeToken(), isTrue);
      expect(h.store.credentials, isNull);
      expect(h.accountState.status, LeaderboardAccountStatus.signedOut);
      expect(h.accountState.failure?.code, 'unauthorized');
    });

    test('revokeToken failure branches keep or surface state safely', () async {
      final h = await _harness();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.revokeTokenHandler = () async =>
          throw _failure(status: 503, code: 'down');
      await h.account.refresh();
      expect(await h.account.revokeToken(), isFalse);
      expect(h.accountState.status, LeaderboardAccountStatus.signedIn);
      expect(h.accountState.failure?.code, 'down');

      h.api.revokeTokenHandler = () async =>
          const LeaderboardRevokeResult(revoked: true);
      h.store.clearUnavailable = true;
      expect(await h.account.revokeToken(), isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.credentialStorageUnavailable,
      );
    });

    test(
      'rotateRecoveryCode updates token, expiry and one-time info',
      () async {
        final h = await _harness();
        expect(await h.account.rotateRecoveryCode('old'), isFalse);
        seedNativeCredentials(h.store);
        h.api.getMeHandler = () async => testMe();
        h.api.rotateRecoveryCodeHandler = (code) async =>
            const LeaderboardRecoveryRotation(
              recoveryCode: 'new-code',
              token: 'new-token',
              tokenExpiresAt: 999,
            );
        await h.account.refresh();
        expect(await h.account.rotateRecoveryCode('old'), isTrue);
        expect(h.store.credentials?.token, 'new-token');
        expect(h.accountState.me?.tokenExpiresAt, 999);
        expect(h.accountState.recoveryInfo?.recoveryCode, 'new-code');
        expect(
          h.accountState.recoveryInfo?.playerId,
          'pl_0123456789abcdef0123456789abcdef',
        );
        expect(
          h.accountState.recoveryInfo?.publicId,
          'pb_0123456789abcdef0123456789abcdef',
        );
      },
    );

    test('rotateRecoveryCode web and failure branches', () async {
      final h = await _harness(web: true);
      h.api.getMeHandler = () async => testMe();
      h.api.rotateRecoveryCodeHandler = (code) async =>
          const LeaderboardRecoveryRotation(
            recoveryCode: 'web-code',
            tokenExpiresAt: 100,
          );
      await h.account.refresh();
      expect(await h.account.rotateRecoveryCode('old'), isTrue);
      expect(h.accountState.recoveryInfo?.playerId, isNull);
      expect(h.accountState.recoveryInfo?.recoveryCode, 'web-code');

      h.api.rotateRecoveryCodeHandler = (_) async =>
          throw _failure(status: 403, code: 'recovery_code_invalid');
      expect(await h.account.rotateRecoveryCode('old'), isFalse);
      expect(h.accountState.failure?.code, 'recovery_code_invalid');
    });

    test('native rotateRecoveryCode missing token fails closed', () async {
      final h = await _harness();
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.rotateRecoveryCodeHandler = (_) async =>
          const LeaderboardRecoveryRotation(
            recoveryCode: 'new-code',
            tokenExpiresAt: 10,
          );
      await h.account.refresh();
      expect(await h.account.rotateRecoveryCode('old'), isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.missingSessionToken,
      );
    });
  });

  group('privacy, callsign and deletion', () {
    test('updatePrivacy requires session and updates the flag', () async {
      final h = await _harness();
      expect(
        await h.account.updatePrivacy(hideCallsign: true, recoveryCode: 'c'),
        isFalse,
      );
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.notSignedIn,
      );
      seedNativeCredentials(h.store);
      h.api.getMeHandler = () async => testMe();
      h.api.updatePrivacyHandler = (hide, code) async =>
          LeaderboardPrivacyResult(hideCallsign: hide);
      await h.account.refresh();
      expect(
        await h.account.updatePrivacy(hideCallsign: true, recoveryCode: 'c'),
        isTrue,
      );
      expect(h.accountState.me?.hideCallsign, isTrue);
      h.api.updatePrivacyHandler = (_, _) async =>
          throw _failure(status: 403, code: 'recovery_code_invalid');
      expect(
        await h.account.updatePrivacy(hideCallsign: false, recoveryCode: 'c'),
        isFalse,
      );
      expect(h.accountState.failure?.code, 'recovery_code_invalid');
    });

    test('changeCallsign replaces the me snapshot', () async {
      final h = await _harness();
      expect(
        await h.account.changeCallsign(callsign: 'JA1ABC', recoveryCode: 'c'),
        isFalse,
      );
      h.account.accountState = LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: LeaderboardAccountSnapshot(me: testMe()),
      );
      h.api.changeCallsignHandler = (call, code) async => testMe();
      expect(
        await h.account.changeCallsign(callsign: 'JA1ABC', recoveryCode: 'c'),
        isTrue,
      );
      expect(
        h.accountState.me?.publicId,
        'pb_0123456789abcdef0123456789abcdef',
      );
      h.api.changeCallsignHandler = (_, _) async =>
          throw _failure(status: 409, code: 'callsign_taken');
      expect(
        await h.account.changeCallsign(callsign: 'JA1ABC', recoveryCode: 'c'),
        isFalse,
      );
      expect(h.accountState.failure?.code, 'callsign_taken');
    });

    test('submitClaim returns the pending claim or null', () async {
      final h = await _harness();
      expect(
        await h.account.submitClaim(callsign: 'JA1ABC', evidenceRef: 'r'),
        isNull,
      );
      h.account.accountState = LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: LeaderboardAccountSnapshot(me: testMe()),
      );
      h.api.submitClaimHandler = (call, ref) async =>
          const LeaderboardClaimResult(claimId: 'clm_1', status: 'pending');
      final claim = await h.account.submitClaim(
        callsign: 'JA1ABC',
        evidenceRef: 'ref',
      );
      expect(claim?.claimId, 'clm_1');
      h.api.submitClaimHandler = (_, _) async =>
          throw _failure(status: 409, code: 'claim_exists');
      expect(
        await h.account.submitClaim(callsign: 'JA1ABC', evidenceRef: 'ref'),
        isNull,
      );
      expect(h.accountState.failure?.code, 'claim_exists');
    });

    test('deleteMe and cancelDeletion toggle pending deletion', () async {
      final h = await _harness();
      expect(await h.account.deleteMe('code'), isFalse);
      h.account.accountState = LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: LeaderboardAccountSnapshot(me: testMe()),
      );
      h.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
        status: 'pending_deletion',
        purgeAfter: 1234,
      );
      expect(await h.account.deleteMe('code'), isTrue);
      expect(h.accountState.pendingDeletion, isTrue);
      expect(h.accountState.purgeAfter, 1234);
      expect(h.accountState.me, isNotNull);

      h.api.cancelDeletionHandler = (code, playerId) async =>
          const LeaderboardCancelDeletionResult(status: 'active');
      expect(
        await h.account.cancelDeletion(recoveryCode: 'code', playerId: 'pl'),
        isTrue,
      );
      expect(h.accountState.pendingDeletion, isFalse);
      expect(h.accountState.purgeAfter, isNull);

      h.api.deleteMeHandler = (_) async =>
          throw _failure(status: 503, code: 'down');
      expect(await h.account.deleteMe('code'), isFalse);
      expect(h.accountState.failure?.code, 'down');
      h.api.cancelDeletionHandler = (_, _) async =>
          throw _failure(status: 409, code: 'not_pending');
      expect(await h.account.cancelDeletion(recoveryCode: 'c'), isFalse);
      expect(h.accountState.failure?.code, 'not_pending');
    });

    test('cancelDeletion requires a session', () async {
      final h = await _harness();
      expect(await h.account.cancelDeletion(recoveryCode: 'c'), isFalse);
      expect(
        h.accountState.failure?.client,
        LeaderboardClientFailure.notSignedIn,
      );
    });

    test('hideRun and unhideRun call the matching endpoints', () async {
      final h = await _harness();
      expect(await h.account.hideRun('run_1', 'c'), isFalse);
      h.account.accountState = LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: LeaderboardAccountSnapshot(me: testMe()),
      );
      h.api.hideRunHandler = (runId, code) async =>
          LeaderboardRunVisibilityResult(runId: runId, visibility: 'hidden');
      h.api.unhideRunHandler = (runId, code) async =>
          LeaderboardRunVisibilityResult(runId: runId, visibility: 'public');
      expect(await h.account.hideRun('run_1', 'c'), isTrue);
      expect(await h.account.unhideRun('run_1', 'c'), isTrue);
      expect(h.api.calls, containsAll(<String>['hideRun', 'unhideRun']));
      h.api.hideRunHandler = (_, _) async =>
          throw _failure(status: 404, code: 'not_found');
      expect(await h.account.hideRun('run_1', 'c'), isFalse);
      expect(h.accountState.failure?.code, 'not_found');
    });
  });
}

LeaderboardMe _meWithTicket() => testMe();
