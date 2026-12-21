import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/mix_pcm.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  test(
    'contest registry provides the requested common SSB training templates',
    () {
      expect(
        ContestRegistry.all.map((item) => item.id),
        containsAll(<String>[
          'CQ-WPX',
          'CQ-WW-SSB',
          'ARRL-DX',
          'IARU-HF',
          'JIDX-SSB',
        ]),
      );
      expect(ContestRegistry.byId('missing').id, 'CQ-WPX');
    },
  );

  test('mixPcm16 handles empty, single and overlapping clips', () {
    final pcm = Uint8List.fromList(List<int>.generate(80, (index) => index));

    expect(mixPcm16(const []), isEmpty);
    expect(mixPcm16([pcm]), pcm);
    expect(mixPcm16([pcm, pcm]).length, greaterThan(pcm.length));
  });

  test(
    'audio effects are deterministic and advanced profile speeds audio up',
    () {
      final pcm = Uint8List.fromList(List<int>.generate(80, (index) => index));
      const profile = AudioTrainingProfile(
        difficulty: TrainingDifficulty.advanced,
        seeds: TrainingSeeds(questionSeed: 7, audioSeed: 7),
        volume: 1,
      );
      final first = AudioTrainingEffects(profile).apply(pcm);
      final second = AudioTrainingEffects(profile).apply(pcm);
      expect(first, second);
      expect(first.length, lessThan(pcm.length));
    },
  );

  test('session review records accuracy, error categories, and seed', () {
    final metadata = TrainingRunMetadata(
      session: TrainingSession(
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX SSB',
        modeId: TrainingMode.pileup.id,
        difficultyId: TrainingDifficulty.advanced.id,
      ),
      environment: const TrainingRunEnvironment(
        seeds: TrainingSeeds(questionSeed: 99, audioSeed: 100),
      ),
      start: TrainingRunStart(
        runId: 'run-1',
        startedAt: DateTime.utc(2026, 1, 1, 12),
      ),
    );
    final qsos = <QsoTableData>[
      const QsoTableData(
        id: 1,
        utcInSeconds: 20,
        runId: 'run-1',
        stationCallsign: 'BI1ABC',
        callsign: 'JA1XYZ',
        callsignCorrect: 'JA1XYZ',
        exchange: '12',
        exchangeCorrect: '12',

        isMarked: false,
      ),
      const QsoTableData(
        id: 2,
        utcInSeconds: 40,
        runId: 'run-1',
        stationCallsign: 'BI1ABC',
        callsign: 'K1ABC',
        callsignCorrect: 'K1ABD',
        exchange: '13',
        exchangeCorrect: '14',

        isMarked: false,
      ),
    ];
    final review = TrainingRunReview.fromQsos(
      metadata: metadata,
      qsos: qsos,
      score: 42,
      timing: TrainingRunTiming(endedAt: DateTime.now().toUtc()),
    );
    expect(review.accuracy, .5);
    expect(review.callsignErrors, 1);
    expect(review.exchangeErrors, 1);
    final decoded = TrainingRunReview.decode(review.encode()).metadata;
    expect(decoded.questionSeed, 99);
    expect(decoded.audioSeed, 100);
    final withDuplicate = TrainingRunReview.fromQsos(
      metadata: metadata,
      qsos: [
        ...qsos,
        qsos.first.copyWith(id: 3, exchange: '999'),
      ],
      score: 42,
      timing: TrainingRunTiming(endedAt: DateTime.now().toUtc()),
    );
    expect(withDuplicate.qsoCount, 2);
    expect(withDuplicate.correctCount, 1);
    expect(withDuplicate.duplicateCount, 1);
    expect(withDuplicate.exchangeErrors, 1);
    expect(TrainingRunReview.decode(withDuplicate.encode()).duplicateCount, 1);
  });
}
