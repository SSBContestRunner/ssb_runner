import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/update/update.dart';

import '../helpers/update_fakes.dart';

void main() {
  group('release discovery parsers', () {
    test('parses Atom entries, skips malformed tags and honours the limit', () {
      expect(parseAtomTags(sampleAtom), [
        'v0.5.0-alpha02',
        'v0.5.0',
        'v0.3.0-alpha-04',
      ]);
      expect(parseAtomTags(sampleAtom, maxEntries: 1), ['v0.5.0-alpha02']);
      expect(() => parseAtomTags('<not-xml'), throwsFormatException);
      expect(() => parseAtomTags('<html></html>'), throwsFormatException);
      expect(
        parseAtomTags('''
<feed>
  <entry><link rel="self" href="/x"/></entry>
  <entry><id>tag:github.com,2008:Repository/1/v0.6.0</id></entry>
  <entry><link rel="alternate" href="https://github.com/o/r/releases/tag/x"/></entry>
</feed>'''),
        ['v0.6.0', 'x'],
      );
      expect(
        parseAtomTags('<feed><entry><link rel="alternate"/></entry></feed>'),
        isEmpty,
      );
      expect(
        parseAtomTags('<feed><entry><id>not-a-link</id></entry></feed>'),
        isEmpty,
      );
    });

    test('parses REST and latest payloads defensively', () {
      expect(
        parseReleasesPayload([
          {'tag_name': 'v0.5.0', 'draft': false},
          {'tag_name': 'v0.4.0', 'draft': true},
          'garbage',
          {'tag_name': 5},
          {'tag_name': 'v0.3.0'},
        ]),
        ['v0.5.0', 'v0.3.0'],
      );
      expect(parseReleasesPayload(['a', 'b'], maxEntries: 0), isEmpty);
      expect(() => parseReleasesPayload({'x': 1}), throwsFormatException);
      expect(parseLatestReleasePayload({'tag_name': 'v0.5.0'}), 'v0.5.0');
      expect(parseLatestReleasePayload({'tag_name': ''}), isNull);
      expect(parseLatestReleasePayload({'tag_name': 5}), isNull);
      expect(parseLatestReleasePayload([]), isNull);
      expect(() => decodeUpdateJson([123]), throwsFormatException);
    });
  });

  group('discovery and checker', () {
    test('orders valid tags newest first without duplicates', () {
      expect(
        orderCandidateTags([
          'v0.4.0-alpha03',
          'v0.3.0-alpha-04',
          'v0.4.0-alpha03',
          'v0.5.0',
          'v0.4.0',
          'bad',
        ]),
        ['v0.5.0', 'v0.4.0', 'v0.4.0-alpha03'],
      );
    });

    test('discovers through Atom and falls back to REST when needed', () async {
      final transport = FakeUpdateTransport()
        ..reply(updateReleasesAtomUri(), body: utf8.encode(sampleAtom))
        ..reply(
          updateLatestReleaseApiUri(),
          body: utf8.encode('{"tag_name":"v0.5.0"}'),
        );
      final checker = UpdateChecker(
        transport: transport,
        config: const UpdateSourceConfig(appVersion: '0.4.0'),
      );
      final discovered = await ReleaseDiscoverer(
        fetcher: UpdateFetcher(transport: transport, config: checker.config),
      ).discover();
      expect(discovered.complete, isTrue);
      expect(discovered.tags.first, 'v0.5.0');
      expect(discovered.latestStableTag, 'v0.5.0');

      final fallback = FakeUpdateTransport()
        ..reply(updateReleasesAtomUri(), statusCode: 500)
        ..reply(updateLatestReleaseApiUri(), statusCode: 403)
        ..reply(
          updateReleasesApiUri(),
          body: utf8.encode(
            '[{"tag_name":"v0.5.0"},{"tag_name":"v0.5.0-alpha01"}]',
          ),
        );
      final rest = await ReleaseDiscoverer(
        fetcher: UpdateFetcher(transport: fallback, config: checker.config),
      ).discover();
      expect(rest.complete, isFalse);
      expect(rest.tags, ['v0.5.0', 'v0.5.0-alpha01']);

      final broken = FakeUpdateTransport();
      final none = await ReleaseDiscoverer(
        fetcher: UpdateFetcher(transport: broken, config: checker.config),
      ).discover();
      expect(none.tags, isEmpty);
      expect(none.complete, isFalse);
    });

    test('checker verifies signed manifests and skips unsigned tags', () async {
      final update = await buildSignedUpdate();
      final transport = FakeUpdateTransport()
        ..reply(updateReleasesAtomUri(), body: utf8.encode(sampleAtom))
        ..reply(
          updateLatestReleaseApiUri(),
          body: utf8.encode('{"tag_name":"v0.5.0"}'),
        );
      registerRelease(transport, update);
      final checker = UpdateChecker(
        transport: transport,
        config: UpdateSourceConfig(
          appVersion: '0.4.0',
          trustedKeys: [update.trustedKey],
        ),
      );
      final result = await checker.check();
      expect(result.complete, isTrue);
      expect(result.failure, isNull);
      expect(result.candidates, hasLength(1));
      expect(result.candidates.single.manifest.buildNumber, 500001);
      expect(
        result.candidates.single.manifestSha256,
        update.candidate.manifestSha256,
      );
    });

    test(
      'checker stops on signature failure and reports incomplete fetches',
      () async {
        final update = await buildSignedUpdate();
        final tampered = FakeUpdateTransport()
          ..reply(updateReleasesAtomUri(), body: utf8.encode(sampleAtom))
          ..reply(
            updateLatestReleaseApiUri(),
            body: utf8.encode('{"tag_name":"v0.5.0"}'),
          );
        registerRelease(tampered, update);
        tampered.reply(
          updateSignatureUri('v0.5.0'),
          body: utf8.encode('${base64Encode(List<int>.filled(64, 1))}\n'),
        );
        final config = UpdateSourceConfig(
          appVersion: '0.4.0',
          trustedKeys: [update.trustedKey],
        );
        final invalid = await UpdateChecker(
          transport: tampered,
          config: config,
        ).check();
        expect(invalid.failure, UpdateFailure.signature);
        expect(invalid.candidates, isEmpty);
        // Official recheck fetched the pair a second time.
        expect(tampered.countWhere((u) => u == updateManifestUri('v0.5.0')), 2);

        final incomplete = FakeUpdateTransport()
          ..reply(updateReleasesAtomUri(), body: utf8.encode(sampleAtom))
          ..reply(
            updateLatestReleaseApiUri(),
            body: utf8.encode('{"tag_name":"v0.5.0"}'),
          );
        registerRelease(incomplete, update);
        incomplete.reply(updateManifestUri('v0.5.0-alpha02'), statusCode: 500);
        final partial = await UpdateChecker(
          transport: incomplete,
          config: config,
        ).check();
        expect(partial.complete, isFalse);
        expect(partial.failure, isNull);
        expect(partial.candidates, hasLength(1));

        final mismatch = FakeUpdateTransport()
          ..reply(updateReleasesAtomUri(), body: utf8.encode(sampleAtom))
          ..reply(
            updateLatestReleaseApiUri(),
            body: utf8.encode('{"tag_name":"v0.5.0"}'),
          );
        registerRelease(mismatch, update);
        mismatch
          ..reply(
            updateManifestUri('v0.5.0-alpha02'),
            body: update.manifestBytes,
          )
          ..reply(
            updateSignatureUri('v0.5.0-alpha02'),
            body: utf8.encode('${base64Encode(update.signatureBytes)}\n'),
          );
        final mismatchResult = await UpdateChecker(
          transport: mismatch,
          config: config,
        ).check();
        expect(mismatchResult.failure, UpdateFailure.signature);
      },
    );

    test('empty discovery yields offline failure without candidates', () async {
      final result = await UpdateChecker(
        transport: FakeUpdateTransport(),
        config: const UpdateSourceConfig(appVersion: '0.4.0'),
      ).check();
      expect(result.candidates, isEmpty);
      expect(result.complete, isFalse);
      expect(result.failure, UpdateFailure.offline);
    });

    test('fetcher maps transport, body and timeout failures', () async {
      const config = UpdateSourceConfig(appVersion: '0.4.0');
      final uri = Uri.parse('https://github.com/ok');

      final oversized = UpdateFetcher(
        transport: FakeUpdateTransport()..reply(uri, body: const [1, 2, 3]),
        config: config,
      );
      await expectLater(
        oversized.getBody(
          uri,
          maxBytes: 2,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.failure,
            'failure',
            UpdateFailure.format,
          ),
        ),
      );

      final slowSend = UpdateFetcher(
        transport: FakeUpdateTransport()
          ..reply(
            uri,
            body: const [1],
            delay: const Duration(milliseconds: 50),
          ),
        config: config,
      );
      await expectLater(
        slowSend.getBody(
          uri,
          maxBytes: 10,
          timeout: const Duration(milliseconds: 1),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.failure,
            'failure',
            UpdateFailure.timeout,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final slowBody = UpdateFetcher(
        transport: FakeUpdateTransport()
          ..reply(
            uri,
            stream: Stream<List<int>>.fromFuture(
              Future.delayed(const Duration(milliseconds: 50), () => const [1]),
            ),
          ),
        config: config,
      );
      await expectLater(
        slowBody.getBody(
          uri,
          maxBytes: 10,
          timeout: const Duration(milliseconds: 1),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.failure,
            'failure',
            UpdateFailure.timeout,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final failing = UpdateFetcher(
        transport: FakeUpdateTransport()
          ..reply(uri, failure: UpdateFailure.http),
        config: config,
      );
      await expectLater(
        failing.getBody(uri, maxBytes: 10, timeout: const Duration(seconds: 1)),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.failure,
            'failure',
            UpdateFailure.http,
          ),
        ),
      );

      final streamError = UpdateFetcher(
        transport: FakeUpdateTransport()
          ..reply(
            uri,
            stream: Stream<List<int>>.error(const FormatException('bad')),
          ),
        config: config,
      );
      await expectLater(
        streamError.getBody(
          uri,
          maxBytes: 10,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.failure,
            'failure',
            UpdateFailure.format,
          ),
        ),
      );

      final socketError = UpdateFetcher(
        transport: FakeUpdateTransport()
          ..reply(uri, stream: Stream<List<int>>.error(StateError('socket'))),
        config: config,
      );
      await expectLater(
        socketError.getBody(
          uri,
          maxBytes: 10,
          timeout: const Duration(seconds: 1),
        ),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.failure,
            'failure',
            UpdateFailure.offline,
          ),
        ),
      );
    });

    test(
      'checker appends the latest stable tag outside the candidate window',
      () async {
        final update = await buildSignedUpdate();
        const atom =
            '<feed>'
            '<entry><id>tag:github.com,2008:Repository/1/v0.6.0-alpha01</id></entry>'
            '<entry><id>tag:github.com,2008:Repository/1/v0.5.0</id></entry>'
            '</feed>';
        final transport = FakeUpdateTransport()
          ..reply(updateReleasesAtomUri(), body: utf8.encode(atom))
          ..reply(
            updateLatestReleaseApiUri(),
            body: utf8.encode('{"tag_name":"v0.5.0"}'),
          );
        registerRelease(transport, update);
        final result = await UpdateChecker(
          transport: transport,
          config: UpdateSourceConfig(
            appVersion: '0.4.0',
            trustedKeys: [update.trustedKey],
            limits: const UpdateLimits(maxCandidates: 1),
          ),
        ).check();
        expect(result.candidates.single.manifest.tag, 'v0.5.0');
        expect(
          transport.countWhere((uri) => uri == updateManifestUri('v0.5.0')),
          1,
        );
      },
    );

    test('checker treats unparsable manifests as signature failures', () async {
      final update = await buildSignedUpdate();
      const atom =
          '<feed><entry>'
          '<id>tag:github.com,2008:Repository/1/v0.5.0</id>'
          '</entry></feed>';
      final transport = FakeUpdateTransport()
        ..reply(updateReleasesAtomUri(), body: utf8.encode(atom))
        ..reply(
          updateLatestReleaseApiUri(),
          body: utf8.encode('{"tag_name":"v0.5.0"}'),
        )
        ..reply(updateManifestUri('v0.5.0'), body: utf8.encode('not json'))
        ..reply(
          updateSignatureUri('v0.5.0'),
          body: utf8.encode('${base64Encode(update.signatureBytes)}\n'),
        );
      final result = await UpdateChecker(
        transport: transport,
        config: UpdateSourceConfig(
          appVersion: '0.4.0',
          trustedKeys: [update.trustedKey],
        ),
      ).check();
      expect(result.failure, UpdateFailure.signature);
      expect(result.candidates, isEmpty);
    });
  });

  group('selection', () {
    Future<List<SignedUpdate>> releases() async => [
      await buildSignedUpdate(),
      await buildSignedUpdate(
        tag: 'v0.6.0-alpha01',
        version: '0.6.0',
        buildNumber: 600001,
      ),
      await buildSignedUpdate(
        tag: 'v0.6.0-beta01',
        version: '0.6.0',
        buildNumber: 600002,
      ),
    ];

    UpdateSelectionContext context({
      UpdateChannel channel = UpdateChannel.stable,
      String version = '0.4.0',
      int build = 400003,
      String? skippedTag,
      VerifiedChannelState? verified,
    }) {
      return UpdateSelectionContext(
        channel: channel,
        installed: InstalledRelease(
          version: parseCoreVersion(version),
          buildNumber: build,
        ),
        skippedTag: skippedTag,
        verified: verified,
      );
    }

    test('filters by channel and picks the highest verified build', () async {
      final list = await releases();
      final result = UpdateCheckResult(
        candidates: list.map((u) => u.candidate).toList(),
        complete: true,
      );
      final stable = selectUpdate(result, context());
      expect(stable.status, UpdateSelectionStatus.available);
      expect(stable.canDownload, isTrue);
      expect(stable.candidate!.manifest.tag, 'v0.5.0');
      final preview = selectUpdate(
        result,
        context(channel: UpdateChannel.preview),
      );
      expect(preview.status, UpdateSelectionStatus.available);
      expect(preview.candidate!.manifest.tag, 'v0.6.0-alpha01');
      expect(preview.channel, UpdateChannel.preview);

      final newerInstalled = selectUpdate(
        result,
        context(version: '0.6.0', build: 600000),
      );
      expect(newerInstalled.status, UpdateSelectionStatus.upToDate);
      expect(newerInstalled.canDownload, isFalse);

      final skipped = selectUpdate(result, context(skippedTag: 'v0.5.0'));
      expect(skipped.status, UpdateSelectionStatus.skipped);
    });

    test(
      'reports missing install metadata, missing releases and failures',
      () async {
        final update = (await releases()).first;
        final complete = UpdateCheckResult(
          candidates: [update.candidate],
          complete: true,
        );
        expect(
          selectUpdate(complete, context(version: 'bad')).status,
          UpdateSelectionStatus.unsupported,
        );
        expect(
          selectUpdate(complete, context(build: 999)).status,
          UpdateSelectionStatus.unsupported,
        );
        expect(
          selectUpdate(
            const UpdateCheckResult(candidates: [], complete: true),
            context(),
          ).status,
          UpdateSelectionStatus.noSignedRelease,
        );
        expect(
          selectUpdate(
            const UpdateCheckResult(candidates: [], complete: false),
            context(),
          ).status,
          UpdateSelectionStatus.incomplete,
        );
        expect(
          selectUpdate(
            const UpdateCheckResult(
              candidates: [],
              complete: false,
              failure: UpdateFailure.signature,
            ),
            context(),
          ).status,
          UpdateSelectionStatus.integrityFailed,
        );
        expect(
          selectUpdate(
            const UpdateCheckResult(
              candidates: [],
              complete: false,
              failure: UpdateFailure.conflict,
            ),
            context(),
          ).status,
          UpdateSelectionStatus.conflict,
        );
        expect(
          selectUpdate(
            UpdateCheckResult(candidates: [update.candidate], complete: true),
            context(version: '0.5.0', build: 500001),
          ).status,
          UpdateSelectionStatus.upToDate,
        );
      },
    );

    test(
      'rejects rollback, same-build different-package and ledger conflicts',
      () async {
        final stable = await buildSignedUpdate();
        final alpha = await buildSignedUpdate(
          tag: 'v0.6.0-alpha01',
          version: '0.6.0',
          buildNumber: 600001,
        );
        final ledger = VerifiedChannelState(
          highestBuild: 500001,
          proof: CachedProof(
            manifestBase64: base64Encode(stable.manifestBytes),
            signatureBase64: base64Encode(stable.signatureBytes),
            manifestSha256: stable.candidate.manifestSha256,
          ),
        );
        expect(
          selectUpdate(
            UpdateCheckResult(
              candidates: [alpha.candidate, stable.candidate],
              complete: true,
            ),
            context(channel: UpdateChannel.preview, verified: ledger),
          ).status,
          UpdateSelectionStatus.available,
        );
        final regressed = await buildSignedUpdate(
          assetBytes: {
            'ssb_runner-0.5.0+500001-windows-setup.exe': [1, 2, 3],
          },
        );
        expect(
          selectUpdate(
            UpdateCheckResult(
              candidates: [regressed.candidate],
              complete: true,
            ),
            context(verified: ledger),
          ).status,
          UpdateSelectionStatus.conflict,
        );
        expect(
          selectUpdate(
            UpdateCheckResult(
              candidates: [regressed.candidate, stable.candidate],
              complete: true,
            ),
            context(),
          ).status,
          UpdateSelectionStatus.conflict,
        );
        final duplicate = selectUpdate(
          UpdateCheckResult(
            candidates: [stable.candidate, regressed.candidate],
            complete: true,
          ),
          context(),
        );
        expect(duplicate.status, UpdateSelectionStatus.conflict);
        final lowerLedger = VerifiedChannelState(
          highestBuild: 500001,
          proof: ledger.proof,
        );
        final older = await buildSignedUpdate(
          tag: 'v0.4.1',
          version: '0.4.1',
          buildNumber: 401001,
        );
        expect(
          selectUpdate(
            UpdateCheckResult(candidates: [older.candidate], complete: true),
            context(verified: lowerLedger),
          ).status,
          UpdateSelectionStatus.upToDate,
        );
        expect(
          selectUpdate(
            UpdateCheckResult(candidates: [stable.candidate], complete: false),
            context(),
          ).status,
          UpdateSelectionStatus.incomplete,
        );
      },
    );

    test(
      'advances verified state only for higher builds and restores proofs',
      () async {
        final older = await buildSignedUpdate();
        final newer = await buildSignedUpdate();
        final state = advanceVerifiedState(null, older.candidate)!;
        expect(state.highestBuild, 500001);
        expect(advanceVerifiedState(state, older.candidate), same(state));
        final higher = await buildSignedUpdate(
          tag: 'v0.6.0',
          version: '0.6.0',
          buildNumber: 600001,
        );
        final advanced = advanceVerifiedState(state, higher.candidate)!;
        expect(advanced.highestBuild, 600001);
        final cached = await restoreCachedCandidate(
          proof: state.proof,
          trustedKeys: [older.trustedKey],
        );
        expect(cached!.manifestSha256, older.candidate.manifestSha256);
        final corrupt = CachedProof(
          manifestBase64: base64Encode(older.manifestBytes),
          signatureBase64: base64Encode(older.signatureBytes),
          manifestSha256: List.filled(64, '0').join(),
        );
        expect(
          await restoreCachedCandidate(
            proof: corrupt,
            trustedKeys: [older.trustedKey],
          ),
          isNull,
        );
        expect(
          await restoreCachedCandidate(
            proof: CachedProof(
              manifestBase64: '!!!',
              signatureBase64: '!!!',
              manifestSha256: state.proof.manifestSha256,
            ),
            trustedKeys: [older.trustedKey],
          ),
          isNull,
        );
        final malformedManifest = utf8.encode('not json');
        expect(
          await restoreCachedCandidate(
            proof: CachedProof(
              manifestBase64: base64Encode(malformedManifest),
              signatureBase64: base64Encode(older.signatureBytes),
              manifestSha256: sha256.convert(malformedManifest).toString(),
            ),
            trustedKeys: [older.trustedKey],
          ),
          isNull,
        );
        expect(
          await restoreCachedCandidate(
            proof: CachedProof(
              manifestBase64: base64Encode(older.manifestBytes),
              signatureBase64: base64Encode(older.signatureBytes),
              manifestSha256: older.candidate.manifestSha256,
            ),
            trustedKeys: const [],
          ),
          isNull,
        );
        expect(newer.manifest.tag, older.manifest.tag);
      },
    );
  });

  group('schedule', () {
    test('initial check is delayed 30 seconds and failures retry hourly', () {
      expect(
        nextAutoCheckDelay(nowMs: 1000, schedule: const ChannelSchedule()),
        const Duration(seconds: 30),
      );
      expect(
        shouldAutoCheck(nowMs: 1000, schedule: const ChannelSchedule()),
        isFalse,
      );
      final success = recordCheckSuccess(const ChannelSchedule(), 1000);
      expect(success.failures, 0);
      expect(
        nextAutoCheckDelay(nowMs: 1000, schedule: success),
        const Duration(hours: 24),
      );
      final failed = recordCheckFailure(success, 2000);
      expect(failed.failures, 1);
      expect(
        nextAutoCheckDelay(nowMs: 2000, schedule: failed),
        const Duration(hours: 1),
      );
      expect(
        shouldAutoCheck(
          nowMs: 2000 + const Duration(hours: 1).inMilliseconds,
          schedule: failed,
        ),
        isTrue,
      );
      var third = failed;
      for (var i = 0; i < 2; i++) {
        third = recordCheckFailure(third, 2000);
      }
      expect(third.failures, 3);
      expect(
        nextAutoCheckDelay(nowMs: 2000, schedule: third),
        const Duration(hours: 24),
      );
      expect(
        nextAutoCheckDelay(
          nowMs: 2000 + const Duration(hours: 25).inMilliseconds,
          schedule: third,
        ),
        Duration.zero,
      );
    });
  });
}
