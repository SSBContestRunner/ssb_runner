import 'dart:async';

const fillRst = 10001;
const clearInput = 10002;

class ContestInputHandler {
  String _hisCall = '';

  String get hisCall => _hisCall;

  String _exchange = '';

  String get exchange => _exchange;

  /// Monotonic revision of the two actual field texts.
  ///
  /// Editing either field by hand or clearing both bumps it once; notifying
  /// the handler again with the same text does not. The state machine carries
  /// this value in its input snapshot so an edit can invalidate a pending
  /// no-match readback without cancelling it on a redundant notification.
  int _editRevision = 0;
  int get editRevision => _editRevision;

  bool Function()? _isQsoComposingQuery;

  /// Installs the console's synchronous "is an IME composing in the focused
  /// QSO field" query. Returns a deregistration handle bound to [query];
  /// when a newer console installs its own query, an older handle becomes a
  /// no-op so its dispose cannot remove the surviving console's query.
  void Function() registerQsoComposingQuery(bool Function() query) {
    _isQsoComposingQuery = query;
    return () {
      if (identical(_isQsoComposingQuery, query)) {
        _isQsoComposingQuery = null;
      }
    };
  }

  /// Whether the focused QSO field currently has an open IME composition.
  /// Returns false when no console is mounted.
  bool get isQsoComposing => _isQsoComposingQuery?.call() ?? false;

  // Broadcast: the handler outlives every console widget, so a remounted
  // console must be able to subscribe again after the previous one unsubscribed.
  final _inputControlStreamController = StreamController<int>.broadcast();

  Stream<int> get inputControlStream => _inputControlStreamController.stream;

  /// Notified whenever the operator edits a field by hand (not on [clear]),
  /// so the listening timeout can restart instead of interrupting the typing.
  void Function()? onInputChanged;

  void onCallEdit(String call) {
    if (_hisCall == call) {
      return;
    }
    _hisCall = call;
    _editRevision++;
    onInputChanged?.call();
  }

  void onExchangeEdit(String exchange) {
    if (_exchange == exchange) {
      return;
    }
    _exchange = exchange;
    _editRevision++;
    onInputChanged?.call();
  }

  /// Moves the caret to the received-exchange field. Focus is now driven by an
  /// explicit state-machine effect instead of a historical input latch.
  void requestFocusExchange() {
    _inputControlStreamController.sink.add(fillRst);
  }

  void clear() {
    _hisCall = '';
    _exchange = '';
    _editRevision++;
    _inputControlStreamController.sink.add(clearInput);
  }
}
