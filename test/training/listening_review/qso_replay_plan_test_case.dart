import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/listening_review/qso_replay_plan.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

QsoResult _row({
  String? accentDir = 'US',
  String correctCall = 'A1AAA',
  String correctExchange = '123',
  List<String>? callPhonicDirs = const [
    'ICAO',
    'Number',
    'ICAO',
    'ICAO',
    'ICAO',
  ],
  List<String>? exchangePhonicDirs = const ['Number', 'Number', 'Number'],
  String? exchangeReadText,
}) => QsoResult(
  id: 1,
  display: QsoResultDisplay(
    call: QsoResultField(data: correctCall, isCorrect: true),
    exchange: QsoResultField(data: correctExchange, isCorrect: true),
    utc: '00:00',
    corrections: '',
  ),
  replay: QsoResultReplay(
    correctCall: correctCall,
    correctExchange: correctExchange,
    audio: QsoResultAudio(
      accentDir: accentDir,
      phonicTypeId: 'standard',
      callPhonicDirs: callPhonicDirs,
      exchangePhonicDirs: exchangePhonicDirs,
    ),
    flags: const QsoResultFlags(
      hasCorrection: false,
      isPureDupe: false,
      isLegacy: false,
      canReplay: true,
    ),
  ),
  review: QsoReviewMeta(exchangeReadText: exchangeReadText, runId: 'run-1'),
);

void main() {
  test('the replay callsign mirrors the corrected call', () {
    expect(_row(correctCall: 'K1ABC').replayCallsign, 'K1ABC');
  });

  group('availability', () {
    test('a complete row is available for every content', () {
      final availability = qsoReplayAvailability(_row(exchangeReadText: '123'));

      expect(availability.callAvailable, isTrue);
      expect(availability.exchangeAvailable, isTrue);
      expect(availability.callReason, isNull);
      expect(availability.exchangeReason, isNull);
      for (final content in ReplayContent.values) {
        expect(availability.availableFor(content), isTrue, reason: content.id);
        expect(availability.reasonFor(content), isNull, reason: content.id);
      }
    });

    test('the stored exchange text is used before the contest', () {
      final availability = qsoReplayAvailability(
        _row(exchangeReadText: '0040'),
        contestId: 'CQ-WPX',
      );

      expect(availability.exchangeAvailable, isFalse);
      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.phonicMismatch,
      );
    });

    test('the contest formats the exchange when nothing is stored', () {
      final availability = qsoReplayAvailability(_row(), contestId: 'CQ-WPX');

      expect(availability.exchangeAvailable, isTrue);
      expect(availability.availableFor(ReplayContent.both), isTrue);
    });

    test('an unknown contest leaves the exchange unknown', () {
      final availability = qsoReplayAvailability(_row(), contestId: 'NOPE');

      expect(availability.exchangeAvailable, isFalse);
      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.unknownContest,
      );
      expect(availability.callAvailable, isTrue);
      expect(availability.availableFor(ReplayContent.callOnly), isTrue);
      expect(availability.availableFor(ReplayContent.both), isFalse);
    });

    test('a missing contest id leaves the exchange unknown', () {
      final availability = qsoReplayAvailability(_row());

      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.unknownContest,
      );
    });

    test('a known contest with an empty exchange has no text', () {
      final availability = qsoReplayAvailability(
        _row(correctExchange: ''),
        contestId: 'CQ-WPX',
      );

      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.missingExchangeText,
      );
    });

    test('a missing accent disables both segments', () {
      final availability = qsoReplayAvailability(
        _row(accentDir: null, exchangeReadText: '123'),
      );

      expect(availability.callReason, ReplayUnavailableReason.missingMetadata);
      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.missingMetadata,
      );
      expect(availability.availableFor(ReplayContent.callOnly), isFalse);
    });

    test('an empty accent disables both segments', () {
      final availability = qsoReplayAvailability(
        _row(accentDir: '', exchangeReadText: '123'),
      );

      expect(availability.callReason, ReplayUnavailableReason.missingMetadata);
      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.missingMetadata,
      );
    });

    test('an empty callsign cannot be spoken', () {
      final availability = qsoReplayAvailability(
        _row(correctCall: '   ', exchangeReadText: '123'),
      );

      expect(availability.callReason, ReplayUnavailableReason.missingMetadata);
      expect(availability.exchangeAvailable, isTrue);
      expect(availability.availableFor(ReplayContent.exchangeOnly), isTrue);
    });

    test('missing callsign phonic directories are reported', () {
      final availability = qsoReplayAvailability(
        _row(callPhonicDirs: null, exchangeReadText: '123'),
      );

      expect(
        availability.callReason,
        ReplayUnavailableReason.missingPhonicDirs,
      );
    });

    test('a phonic directory count mismatch is reported', () {
      final availability = qsoReplayAvailability(
        _row(callPhonicDirs: const ['ICAO'], exchangeReadText: '123'),
      );

      expect(availability.callReason, ReplayUnavailableReason.phonicMismatch);
    });

    test('an unknown phonic directory is reported', () {
      final availability = qsoReplayAvailability(
        _row(
          callPhonicDirs: const ['Nope', 'Number', 'ICAO', 'ICAO', 'ICAO'],
          exchangeReadText: '123',
        ),
      );

      expect(availability.callReason, ReplayUnavailableReason.phonicMismatch);
    });

    test('missing exchange phonic directories are reported', () {
      final availability = qsoReplayAvailability(
        _row(exchangePhonicDirs: null, exchangeReadText: '123'),
      );

      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.missingPhonicDirs,
      );
    });

    test('an exchange phonic mismatch is reported', () {
      final availability = qsoReplayAvailability(
        _row(exchangePhonicDirs: const ['Number'], exchangeReadText: '123'),
      );

      expect(
        availability.exchangeReason,
        ReplayUnavailableReason.phonicMismatch,
      );
    });
  });

  group('reasonFor', () {
    test('the full replay reports the callsign reason first', () {
      const availability = QsoReplayAvailability(
        callAvailable: false,
        exchangeAvailable: false,
        callReason: ReplayUnavailableReason.missingMetadata,
        exchangeReason: ReplayUnavailableReason.missingPhonicDirs,
      );

      expect(
        availability.reasonFor(ReplayContent.both),
        ReplayUnavailableReason.missingMetadata,
      );
      expect(
        availability.reasonFor(ReplayContent.callOnly),
        ReplayUnavailableReason.missingMetadata,
      );
      expect(
        availability.reasonFor(ReplayContent.exchangeOnly),
        ReplayUnavailableReason.missingPhonicDirs,
      );
    });

    test('the full replay falls back to the exchange reason', () {
      const availability = QsoReplayAvailability(
        callAvailable: true,
        exchangeAvailable: false,
        exchangeReason: ReplayUnavailableReason.missingExchangeText,
      );

      expect(
        availability.reasonFor(ReplayContent.both),
        ReplayUnavailableReason.missingExchangeText,
      );
    });

    test('the full replay reports missing metadata when nothing is known', () {
      const availability = QsoReplayAvailability(
        callAvailable: false,
        exchangeAvailable: false,
      );

      expect(
        availability.reasonFor(ReplayContent.both),
        ReplayUnavailableReason.missingMetadata,
      );
    });
  });
}
