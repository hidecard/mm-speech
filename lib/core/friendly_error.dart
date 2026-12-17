/// User-facing error text: keep honest known messages, strip paths
/// and raw exception prefixes (v1.0 stability audit).
library;

String friendlyError(Object e) {
  var s = e.toString();
  s = s.replaceFirst(RegExp(r'^(Bad state|Exception|StateError):\s*'), '');
  // Strip absolute unix/windows paths.
  s = s.replaceAll(RegExp(r'(/[^\s:]+)+'), '[file]');
  s = s.replaceAll(RegExp(r'[A-Za-z]:\\[^\s:]+'), '[file]');
  if (s.length > 300) {
    var cut = 300;
    final unit = s.codeUnitAt(cut - 1);
    if (unit >= 0xD800 && unit <= 0xDBFF) cut--; // keep surrogate pairs
    s = '${s.substring(0, cut)}…';
  }
  return s.trim().isEmpty ? 'Something went wrong. Please try again.' : s;
}
