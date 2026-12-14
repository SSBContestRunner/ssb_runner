final _callsignSegmentPattern = RegExp(r'^[A-Z0-9]*[0-9][A-Z]+$');

/// Structural breakdown of an amateur radio callsign for partial matching.
///
/// Separates slash modifiers (e.g. `2E0KDT/P`, `9A/DF2AJ`, `9A/S51TA/P`) so
/// suffix matching operates on the core callsign rather than `/P` or `/1`.
class CallsignParts {
  const new({required this.full, required this.base, required this.suffix});

  /// Normalized full callsign (trimmed, uppercased), e.g. `2E0KDT/P`.
  final String full;

  /// Core callsign without portable/area slash modifiers, e.g. `2E0KDT`.
  final String base;

  /// Letters following the last digit of [base], e.g. `KDT` (or `''` if none).
  final String suffix;
}

/// Parses [callsign] into its full form, core [CallsignParts.base] without
/// slash modifiers, and amateur-radio [CallsignParts.suffix].
CallsignParts parseCallsignParts(String callsign) {
  final full = callsign.trim().toUpperCase();
  if (full.isEmpty) {
    return const CallsignParts(full: '', base: '', suffix: '');
  }

  final base = _extractBaseCallsign(full);
  final suffix = _extractSuffix(base);
  return CallsignParts(full: full, base: base, suffix: suffix);
}

String _extractBaseCallsign(String full) {
  if (!full.contains('/')) {
    return full;
  }

  final segments = _nonEmptySegments(full);
  if (segments.isEmpty) {
    return full;
  }
  if (segments.length == 1) {
    return segments.single;
  }

  final callsignSegments = [
    for (final segment in segments)
      if (_callsignSegmentPattern.hasMatch(segment)) segment,
  ];
  if (callsignSegments.isNotEmpty) {
    return _longestSegment(callsignSegments, tiesToLast: true);
  }
  return _longestSegment(segments);
}

List<String> _nonEmptySegments(String full) => [
  for (final raw in full.split('/'))
    if (raw.isNotEmpty) raw,
];

/// Longest segment; [tiesToLast] lets `3W2LI/PD9DX` prefer the trailing one.
String _longestSegment(List<String> segments, {bool tiesToLast = false}) {
  var best = segments.first;
  for (final segment in segments.skip(1)) {
    final replaces = tiesToLast
        ? segment.length >= best.length
        : segment.length > best.length;
    if (replaces) {
      best = segment;
    }
  }
  return best;
}

String _extractSuffix(String base) {
  var lastDigit = -1;
  for (var i = base.length - 1; i >= 0; i--) {
    final code = base.codeUnitAt(i);
    if (code >= 48 && code <= 57) {
      lastDigit = i;
      break;
    }
  }
  if (lastDigit < 0 || lastDigit + 1 >= base.length) {
    return '';
  }

  final tail = base.substring(lastDigit + 1);
  for (var i = 0; i < tail.length; i++) {
    final code = tail.codeUnitAt(i);
    if (code < 65 || code > 90) {
      return '';
    }
  }
  return tail;
}
