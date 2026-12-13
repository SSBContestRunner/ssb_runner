// Keep all possible states in parallel. An open argument list can end at
// any later ')' without retrying earlier splits of the member description.
final _memberChar = RegExp(r'[.0-9A-Za-z_$/<]');
final _space = RegExp(r'\s');

bool _hasBrowserFrame(String trace) {
  var member = true, arguments = false, location = true, suffix = false;
  for (var i = 0; i < trace.length; i++) {
    final c = trace[i];
    if (c == '\n' || c == '\r' || c == '\u2028' || c == '\u2029') {
      if (suffix) return true;
      member = location = true;
      arguments = suffix = false;
      continue;
    }
    suffix = (location && c == ':') ||
        (suffix && c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57);
    location = (location && !_space.hasMatch(c)) || (member && c == '@');
    arguments = arguments || (member && c == '(');
    member = (member && _memberChar.hasMatch(c)) || (arguments && c == ')');
  }
  return suffix;
}
