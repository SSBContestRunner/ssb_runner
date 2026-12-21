import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

/// Builds the safe display model from known element fields.
abstract final class ShareProtocolDisplay {
  /// Builds display fields for a parsed new-protocol message.
  static Map<String, Object?> build(ShareReadContext ctx, String? token) {
    final out = <String, Object?>{};
    final top = ctx.topLevel;
    final result = _first(top, 'r');
    final settings = _first(top, 's');
    final difficulty = _first(top, 'd');
    final challenge = _first(top, 'c');
    final operator = _first(top, 'o');
    final versus = _first(top, 'v');
    final presentation = _first(top, 'p');
    _addUnknown(out, top.where((element) => !element.known).toList());
    out['hasOperator'] = operator != null;
    out['hasVersus'] = versus != null;
    out['hasChallenge'] = challenge != null;
    out['hasResult'] = result != null;
    out['hasPoster'] = result != null;
    _addOperator(out, operator);
    if (result != null) _addResult(out, result);
    _addSettings(out, settings);
    _addDifficulty(out, difficulty);
    _addChallenge(out, challenge);
    _addVersus(out, versus);
    _addPresentation(out, presentation);
    _addCarrier(out, token);
    return out;
  }

  static void _addUnknown(
    Map<String, Object?> out,
    List<ShareProtocolElement> unknown,
  ) {
    if (unknown.isEmpty) return;
    final hasChart = unknown.any((element) => element.typeId == 'chart');
    out['unknownTopLevelCount'] = unknown.length;
    out['hasChartPlaceholder'] = hasChart;
    if (hasChart) out['chartUnknownType'] = 'chart';
    out['unknownTopLevelType'] = unknown.first.typeId;
  }

  static void _addOperator(
    Map<String, Object?> out,
    ShareProtocolElement? operator,
  ) {
    final callsign = operator?.data['cs'];
    if (callsign is String) out['operatorCallsign'] = callsign;
  }

  static void _addSettings(
    Map<String, Object?> out,
    ShareProtocolElement? settings,
  ) {
    final mode = settings?.data['m'];
    if (mode != null) out['mode'] = mode;
  }

  static void _addPresentation(
    Map<String, Object?> out,
    ShareProtocolElement? presentation,
  ) {
    if (presentation == null) return;
    final language = presentation.data['l'];
    if (language != null) out['language'] = language;
    final theme = presentation.data['th'];
    if (theme != null) out['theme'] = theme;
  }

  static void _addCarrier(Map<String, Object?> out, String? token) {
    if (token == null) return;
    out['carrier'] = <String, Object?>{
      'saveTokenMax': ShareProtocolLimits.saveQrTokenMax,
      'tokenChars': token.length,
      'saveTokenHeadroom': ShareProtocolLimits.saveQrTokenMax - token.length,
    };
  }

  static ShareProtocolElement? _first(
    List<ShareProtocolElement> top,
    String typeId,
  ) {
    for (final element in top) {
      if (element.typeId == typeId && element.known) return element;
    }
    return null;
  }

  static void _addResult(
    Map<String, Object?> out,
    ShareProtocolElement result,
  ) {
    final data = result.data;
    _copyInt(out, data, 'sc', 'targetScore');
    _copyInt(out, data, 'q', 'qso');
    _copyInt(out, data, 'ok', 'correct');
    _copyInt(out, data, 'es', 'elapsedSeconds');
    _copyInt(out, data, 'du', 'dupes');
    _copyInt(out, data, 'pc', 'prefixCount');
    _copyInt(out, data, 'ps', 'prefixScore');
    final qso = data['q'];
    final ok = data['ok'];
    if (qso is int && ok is int && qso > 0) {
      out['accuracy'] = ok / qso;
    }
    final elapsed = data['es'];
    if (qso is int && elapsed is int && elapsed > 0) {
      final hourly = qso * 3600;
      out['ratePerHour'] = hourly % elapsed == 0
          ? hourly ~/ elapsed
          : hourly / elapsed;
    }
    if (data['sc'] is int) {
      out['targetScore'] = data['sc'];
      out['nextChallengeTargetScore'] = data['sc'];
    }
  }

  static void _copyInt(
    Map<String, Object?> out,
    Map<String, Object?> data,
    String key,
    String label,
  ) {
    final value = data[key];
    if (value is int) out[label] = value;
  }

  static void _addDifficulty(
    Map<String, Object?> out,
    ShareProtocolElement? difficulty,
  ) {
    if (difficulty == null) return;
    final data = difficulty.data;
    if (data['id'] != null) out['difficultyId'] = data['id'];
    if (data['m'] != null) out['mode'] = data['m'];
    if (data['pv'] != null) out['presetVersion'] = data['pv'];
    out['effectCount'] = difficulty.children.length;
    out['knownEffectCount'] = difficulty.children
        .where((child) => child.known)
        .length;
    out['knownEffects'] = out['knownEffectCount'];
    final unknownEffects = difficulty.children
        .where((child) => !child.known)
        .map((child) => child.typeId)
        .toList(growable: false);
    out['unknownEffects'] = unknownEffects;
    if (data['id'] == 'custom') {
      final hasFingerprint = data['fp'] is String;
      final invalidFingerprint = difficulty.diagnostics.any(
        (diag) => diag.reason == 'fingerprint',
      );
      out['fingerprintReported'] =
          hasFingerprint && unknownEffects.isEmpty && !invalidFingerprint;
      out['fingerprintValid'] =
          hasFingerprint && unknownEffects.isEmpty && !invalidFingerprint;
    }
  }

  static void _addChallenge(
    Map<String, Object?> out,
    ShareProtocolElement? challenge,
  ) {
    if (challenge == null) return;
    for (final values in challenge.requirements.values) {
      for (final capability in values) {
        out.putIfAbsent('requiresCapability', () => capability);
      }
    }
  }

  static void _addVersus(
    Map<String, Object?> out,
    ShareProtocolElement? versus,
  ) {
    if (versus == null) return;
    final score = versus.data['sc'];
    if (score is int) out['versusScore'] = score;
    final blocked =
        versus.data['ok'] is! int ||
        (versus.data['q'] is int &&
            (versus.data['ok']! as int) > (versus.data['q']! as int));
    final invalid = versus.diagnostics.any((diag) => diag.invalidates);
    out['versusVisible'] = score is int && !invalid && !blocked;
  }
}
