import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';

void main() {
  // Issue #97: the handler outlives the console widget, so the stream must
  // accept a fresh listener every time the console is mounted again.
  test(
    'inputControlStream serves a new listener after the first one cancels',
    () async {
      final handler = ContestInputHandler();
      expect(handler.inputControlStream.isBroadcast, isTrue);

      final first = <int>[];
      final firstSubscription = handler.inputControlStream.listen(first.add);
      await Future<void>.delayed(Duration.zero);

      handler.requestFocusExchange();
      await Future<void>.delayed(Duration.zero);
      expect(first, [fillRst]);

      await firstSubscription.cancel();

      final second = <int>[];
      final secondSubscription = handler.inputControlStream.listen(second.add);
      await Future<void>.delayed(Duration.zero);

      // A single-subscription controller would throw here.
      handler
        ..clear()
        ..onSwitchCallsignAndExchange();
      await Future<void>.delayed(Duration.zero);

      expect(second, [clearInput, switchCallsignAndExchange]);
      expect(first, [
        fillRst,
      ], reason: 'the cancelled listener must stay silent');

      await secondSubscription.cancel();
    },
  );
}
