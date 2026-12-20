import 'dart:async';

/// In-memory star state of the question currently being worked.
///
/// The mark belongs to the run and question, not to a callsign string. It is
/// frozen into the sign-off snapshot and reset only when a replacement round is
/// accepted by the state machine.
class ContestQuestionMarks {
  final StreamController<bool> _controller = StreamController<bool>.broadcast();
  bool _marked = false;

  bool get marked => _marked;

  Stream<bool> get stream => _controller.stream;

  void toggle() {
    _marked = !_marked;
    if (!_controller.isClosed) _controller.add(_marked);
  }

  void reset() {
    if (!_marked) return;
    _marked = false;
    if (!_controller.isClosed) _controller.add(false);
  }

  void dispose() {
    unawaited(_controller.close());
  }
}
