/// Whether a listening-review route currently owns keyboard/text input.
///
/// Routes enter/leave via [enterReviewInputIsolation] and
/// [leaveReviewInputIsolation]; a counter keeps stacked review routes intact.
int _reviewRouteDepth = 0;

bool get reviewInputIsolated => _reviewRouteDepth > 0;

void enterReviewInputIsolation() {
  _reviewRouteDepth++;
}

void leaveReviewInputIsolation() {
  if (_reviewRouteDepth > 0) _reviewRouteDepth--;
}
