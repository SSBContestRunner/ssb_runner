import 'dart:async';

const fillRst = 10001;
const switchCallsignAndExchange = 10003;
const clearInput = 10002;

class ContestInputHandler {
  String _hisCall = '';

  String get hisCall => _hisCall;

  String _exchange = '';

  String get exchange => _exchange;

  bool isRstFilled = false;
  final _isRstFilledStreamController = StreamController<bool>.broadcast();

  Stream<bool> get isRstFilledStream => _isRstFilledStreamController.stream;

  // Broadcast: the handler outlives every console widget, so a remounted
  // console must be able to subscribe again after the previous one unsubscribed.
  final _inputControlStreamController = StreamController<int>.broadcast();

  Stream<int> get inputControlStream => _inputControlStreamController.stream;

  /// Notified whenever the operator edits a field by hand (not on [clear]),
  /// so the listening timeout can restart instead of interrupting the typing.
  void Function()? onInputChanged;

  void onCallEdit(String call) {
    _hisCall = call;
    onInputChanged?.call();
  }

  void onExchangeEdit(String exchange) {
    _exchange = exchange;
    onInputChanged?.call();
  }

  void onRstFilled(bool isRstFilledVal) {
    isRstFilled = isRstFilledVal;
    _inputControlStreamController.sink.add(fillRst);
  }

  void onSwitchCallsignAndExchange() {
    _inputControlStreamController.sink.add(switchCallsignAndExchange);
  }

  void clear() {
    _hisCall = '';
    _exchange = '';
    isRstFilled = false;
    _isRstFilledStreamController.add(false);
    _inputControlStreamController.sink.add(clearInput);
  }
}
