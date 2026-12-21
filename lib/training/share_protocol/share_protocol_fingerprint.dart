import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

/// Computes the `difficulty-fp.1` SHA-256 fingerprint for a custom difficulty.
abstract final class ShareDifficultyFingerprint {
  /// Returns the lowercase hex fingerprint, or null when inputs are incomplete.
  static String? compute(ShareProtocolElement difficulty) {
    final data = difficulty.data;
    final b = data['b'];
    if (b is! Map<String, Object?>) return null;
    final lines = <String>[
      'mode=${data['m']}',
      'schema=${b['schema']}',
      'mapping=${b['map']}',
      'dsp=${b['dsp']}',
      'random=${b['rng']}',
      'speed=${data['speed']}',
      'snr=${data['snr']}',
      'hiss=${_boolInt(data['hiss'])}',
      'clip=${_boolInt(data['clip'])}',
      'comp=${data['comp']}',
      'qsb=${_tier(difficulty, 'qsb')}',
      'off=${_tier(difficulty, 'off')}',
      'var=${_tier(difficulty, 'var')}',
      'hints=${_boolInt(data['hints'])}',
      'qrn=${_tier(difficulty, 'qrn')}',
      'beat=${_tier(difficulty, 'beat')}',
      'cw=${_tier(difficulty, 'cw')}',
      'rtty=${_tier(difficulty, 'rtty')}',
      'speech=${_tier(difficulty, 'speech')}',
      'adj=${_adjLine(difficulty)}',
    ];
    if (data['m'] == 'pileup') {
      lines.addAll(<String>[
        'stations=${data['stations']}',
        'overlap=${data['overlap']}',
        'letters=${data['letters']}',
        'floor=${data['floor']}',
        'timing=${b['time']}',
        'vol=${_tier(difficulty, 'vol')}',
        'spd=${_tier(difficulty, 'spd')}',
        'tone=${_tier(difficulty, 'tone')}',
        'freq=${_tier(difficulty, 'freq')}',
      ]);
    }
    if (lines.any((line) => line.endsWith('=null') || line.endsWith(':'))) {
      return null;
    }
    final bytes = utf8.encode(lines.join('\n'));
    return sha256.convert(bytes).toString();
  }

  static int _boolInt(Object? value) => value == true ? 1 : 0;

  static int _tier(ShareProtocolElement difficulty, String typeId) {
    for (final child in difficulty.children) {
      if (child.typeId != typeId) continue;
      final level = child.data['l'];
      return level is int ? level : 0;
    }
    return 0;
  }

  static String _adjLine(ShareProtocolElement difficulty) {
    final adj = _tier(difficulty, 'adj');
    if (adj == 0) return '0';
    return '$adj:${_tier(difficulty, 'leak')}:${_tier(difficulty, 'spl')}';
  }
}
