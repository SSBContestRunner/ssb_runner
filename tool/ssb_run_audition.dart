import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ssb_runner/audio/channel_sim/app_integration.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/pcm_to_wav.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

const int _sampleRate = 24000;

/// Renders a realistic multi-QSO SSB Contest Run audition WAV for every
/// difficulty tier using real voice assets from `assets/voice/` processed
/// through the exact [SsbChannelSession] receive chain.
///
/// Run with: `fvm dart run tool/ssb_run_audition.dart`
void main() {
  const seed = 20261205;

  // Pre-decode all MP3 clips used in the audition sequence to 24 kHz mono PCM16.
  final cache = <String, Uint8List>{};
  Uint8List loadClip(String relativePath) =>
      cache.putIfAbsent(relativePath, () {
        final fullPath = 'assets/voice/$relativePath';
        if (!File(fullPath).existsSync()) {
          throw StateError('Missing voice asset: $fullPath');
        }
        final result = Process.runSync('ffmpeg', <String>[
          '-v',
          'error',
          '-i',
          fullPath,
          '-f',
          's16le',
          '-acodec',
          'pcm_s16le',
          '-ac',
          '1',
          '-ar',
          '$_sampleRate',
          '-',
        ], stdoutEncoding: null);
        if (result.exitCode != 0) {
          throw StateError(
            'ffmpeg decode failed for $fullPath: ${result.stderr}',
          );
        }
        return Uint8List.fromList(result.stdout as List<int>);
      });

  Uint8List spell(String accent, String text) {
    final builder = BytesBuilder(copy: false);
    for (final codeUnit in text.toUpperCase().codeUnits) {
      final ch = String.fromCharCode(codeUnit);
      final isDigit = codeUnit >= 0x30 && codeUnit <= 0x39;
      final dir = isDigit ? 'Number' : 'ICAO';
      builder.add(loadClip('$accent/$dir/$ch.mp3'));
    }
    return builder.toBytes();
  }

  Uint8List concat(List<Uint8List> parts) {
    final builder = BytesBuilder(copy: false);
    parts.forEach(builder.add);
    return builder.toBytes();
  }

  // Build the realistic 3-QSO contest Run script (operator + 3 DX accents).
  final cq = concat(<Uint8List>[
    loadClip('Global/Common/CQ.mp3'),
    loadClip('Global/Common/CONTEST.mp3'),
    spell('Global', 'BA4TB'),
  ]);

  final qso1Call = spell('US', 'W1AW');
  final qso1MyExch = concat(<Uint8List>[
    spell('Global', 'W1AW'),
    loadClip('Global/Common/EXCH.mp3'),
    spell('Global', '001'),
  ]);
  final qso1HisExch = concat(<Uint8List>[
    loadClip('US/Common/ROGER_YOU_ARE_59.mp3'),
    spell('US', '014'),
  ]);

  final qso2Call = spell('JP', 'JA1XYZ');
  final qso2MyExch = concat(<Uint8List>[
    spell('Global', 'JA1XYZ'),
    loadClip('Global/Common/EXCH.mp3'),
    spell('Global', '002'),
  ]);
  final qso2HisExch = concat(<Uint8List>[
    loadClip('JP/Common/ROGER_YOU_ARE_59.mp3'),
    spell('JP', '027'),
  ]);

  final qso3Call = spell('UK', 'G3KLM');
  final qso3MyExch = concat(<Uint8List>[
    spell('Global', 'G3KLM'),
    loadClip('Global/Common/EXCH.mp3'),
    spell('Global', '003'),
  ]);
  final qso3HisExch = concat(<Uint8List>[
    loadClip('UK/Common/ROGER_YOU_ARE_59.mp3'),
    spell('UK', '108'),
  ]);

  final tuQrz = loadClip('Global/Common/TU_QRZ.mp3');

  final events = <_RunEvent>[
    // 2.5 s open band listening before first CQ.
    const _RunEvent.listen(2.5),
    // QSO 1: US W1AW
    _RunEvent.tx(cq),
    const _RunEvent.listen(0.45),
    _RunEvent.rx(qso1Call),
    const _RunEvent.listen(0.35),
    _RunEvent.tx(qso1MyExch),
    const _RunEvent.listen(0.35),
    _RunEvent.rx(qso1HisExch),
    const _RunEvent.listen(0.30),
    _RunEvent.tx(tuQrz),
    // QSO 2: JP JA1XYZ
    const _RunEvent.listen(0.65),
    _RunEvent.rx(qso2Call),
    const _RunEvent.listen(0.35),
    _RunEvent.tx(qso2MyExch),
    const _RunEvent.listen(0.35),
    _RunEvent.rx(qso2HisExch),
    const _RunEvent.listen(0.30),
    _RunEvent.tx(tuQrz),
    // QSO 3: UK G3KLM
    const _RunEvent.listen(0.75),
    _RunEvent.rx(qso3Call),
    const _RunEvent.listen(0.35),
    _RunEvent.tx(qso3MyExch),
    const _RunEvent.listen(0.35),
    _RunEvent.rx(qso3HisExch),
    const _RunEvent.listen(0.30),
    _RunEvent.tx(tuQrz),
    // 4.0 s trailing band listening so QRN/QRM can also be auditioned solo.
    const _RunEvent.listen(4),
  ];

  for (final difficulty in TrainingDifficulty.values) {
    final profile = AudioTrainingProfile(
      difficulty: difficulty,
      seeds: const TrainingSeeds(questionSeed: 1, audioSeed: seed),
      volume: 1,
    );

    final watch = Stopwatch()..start();
    final session = SsbChannelSession(profile);
    final bedPcm = session.bedPcm();
    watch.stop();
    final bedGain = session.resolvedBedVolume();

    // Write calibrated band-only bed audition WAV.
    final scaledBed = _scalePcm(bedPcm, bedGain);
    File('debug/bed_new_${difficulty.id}.wav')
        .writeAsBytesSync(pcm16ToWav(scaledBed));

    // Render full interactive Run timeline mirroring AudioPlayer's exact mix:
    // continuous looping bed (muted during operator TX with 30 ms fade,
    // restored on RX) + linear sum with processed incoming DX clips.
    final timeline = _renderTimeline(
      events: events,
      session: session,
      bedPcm: bedPcm,
      bedGain: bedGain,
    );

    final outPath = 'debug/run_audition_${difficulty.id}.wav';
    File(outPath).writeAsBytesSync(pcm16ToWav(timeline));
    final level = measurePcmLevel(timeline);
    stdout.writeln(
      '${difficulty.id.padRight(9)} | 30s bed gen ${watch.elapsedMilliseconds} ms | '
      'bedGain=${bedGain.toStringAsFixed(3)} | '
      'run ${(timeline.length ~/ 2 / _sampleRate).toStringAsFixed(1)}s '
      'rms=${_db(level.rms)} dBFS peak=${_db(level.peak)} dBFS -> $outPath',
    );
  }
}

Uint8List _renderTimeline({
  required List<_RunEvent> events,
  required SsbChannelSession session,
  required Uint8List bedPcm,
  required double bedGain,
}) {
  // First pass: resolve processed clips and total length.
  final resolved = <(_RunEventKind, Uint8List?, int)>[];
  var totalSamples = 0;

  for (final event in events) {
    switch (event.kind) {
      case _RunEventKind.listen:
        final len = (event.listenSeconds * _sampleRate).round();
        resolved.add((_RunEventKind.listen, null, len));
        totalSamples += len;
      case _RunEventKind.tx:
        final clip = event.pcm!;
        final len = clip.length ~/ 2;
        resolved.add((_RunEventKind.tx, clip, len));
        totalSamples += len;
      case _RunEventKind.rx:
        final processed = session.processIncoming(
          event.pcm!,
          sessionSeconds: totalSamples / _sampleRate,
        );
        final len = processed.length ~/ 2;
        resolved.add((_RunEventKind.rx, processed, len));
        totalSamples += len;
    }
  }

  final bedSamples = bedPcm.length ~/ 2;
  final bedData = ByteData.sublistView(bedPcm);
  final out = Uint8List(totalSamples * 2);
  final outData = ByteData.sublistView(out);

  // Mirror AudioPlayer's 30 ms TX mute / RX unmute ramp.
  final fadeAttackSamples = math.max(1, _sampleRate * 30 ~/ 1000);
  var currentBedGain = bedGain;
  var cursor = 0;

  for (final (kind, clip, len) in resolved) {
    final targetGain = kind == _RunEventKind.tx ? 0.0 : bedGain;
    final clipData = clip == null ? null : ByteData.sublistView(clip);
    final step = (targetGain - currentBedGain) / fadeAttackSamples;

    for (var i = 0; i < len; i++) {
      if (i < fadeAttackSamples) {
        currentBedGain += step;
      } else {
        currentBedGain = targetGain;
      }

      final bedIndex = (cursor + i) % bedSamples;
      final bedVal =
          bedData.getInt16(bedIndex * 2, Endian.little) /
          32768.0 *
          currentBedGain;
      final voiceVal = clipData == null
          ? 0.0
          : clipData.getInt16(i * 2, Endian.little) / 32768.0;
      final mixed = (bedVal + voiceVal).clamp(-1.0, 1.0);
      outData.setInt16(
        (cursor + i) * 2,
        (mixed * 32767.0).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
    cursor += len;
  }

  return out;
}

Uint8List _scalePcm(Uint8List pcm, double gain) {
  final count = pcm.length ~/ 2;
  final input = ByteData.sublistView(pcm);
  final output = Uint8List(count * 2);
  final out = ByteData.sublistView(output);
  for (var i = 0; i < count; i++) {
    final v = (input.getInt16(i * 2, Endian.little) * gain).round();
    out.setInt16(i * 2, v.clamp(-32768, 32767), Endian.little);
  }
  return output;
}

String _db(double linear) =>
    (20 * math.log(math.max(linear, 1e-12)) / math.ln10).toStringAsFixed(1);

enum _RunEventKind { listen, tx, rx }

class _RunEvent {
  const new listen(this.listenSeconds)
    : kind = _RunEventKind.listen,
      pcm = null;

  const new tx(this.pcm) : kind = _RunEventKind.tx, listenSeconds = 0;

  const new rx(this.pcm) : kind = _RunEventKind.rx, listenSeconds = 0;

  final _RunEventKind kind;
  final Uint8List? pcm;
  final double listenSeconds;
}
