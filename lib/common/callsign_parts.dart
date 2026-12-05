final _callsignSegmentPattern = RegExp(r'^[A-Z0-9]*[0-9][A-Z]+$');

/// Structural breakdown of an amateur radio callsign for partial matching.
///
/// Separates slash modifiers (e.g. `2E0KDT/P`, `9A/DF2AJ`, `9A/S51TA/P`) so
/// suffix matching operates on the core callsign rather than `/P` or `/1`.
class CallsignParts {
  const CallsignParts({
    required this.full,
    required this.base,
    required this.suffix,
  });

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

  final segments = [
    for (final raw in full.split('/'))
      if (raw.isNotEmpty) raw,
  ];
  if (segments.isEmpty) {
    return full;
  }
  if (segments.length == 1) {
    return segments.single;
  }

  // Prefer segments shaped like a complete callsign (contains a digit followed
  // by one or more trailing letters). Portable/area modifiers such as `/P`,
  // `/M`, `/MM`, `/QRP`, `/1` and prefix tags such as `9A/`, `CE3/` do not
  // match this shape.
  final callsignSegments = [
    for (final segment in segments)
      if (_callsignSegmentPattern.hasMatch(segment)) segment,
  ];
  if (callsignSegments.isNotEmpty) {
    // If multiple segments look like callsigns (e.g. `3W2LI/PD9DX`), pick the
    // longest (breaking ties toward the last segment).
    var best = callsignSegments.first;
    for (final segment in callsignSegments.skip(1)) {
      if (segment.length >= best.length) {
        best = segment;
      }
    }
    return best;
  }

  // Fallback for exotic callsigns without trailing letters after a digit.
  var longest = segments.first;
  for (final segment in segments.skip(1)) {
    if (segment.length > longest.length) {
      longest = segment;
    }
  }
  return longest;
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
