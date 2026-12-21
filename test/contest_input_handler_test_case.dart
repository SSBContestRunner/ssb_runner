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
        ..requestFocusExchange();
      await Future<void>.delayed(Duration.zero);

      expect(second, [clearInput, fillRst]);
      expect(first, [
        fillRst,
      ], reason: 'the cancelled listener must stay silent');

      await secondSubscription.cancel();
    },
  );

  test('editRevision tracks real text changes and suppresses duplicates', () {
    final handler = ContestInputHandler();
    var notifications = 0;
    handler.onInputChanged = () => notifications++;

    expect(handler.editRevision, 0);
    handler.onCallEdit('K1ABC');
    expect(handler.editRevision, 1);
    expect(notifications, 1);

    // Re-notifying the same normalized text (e.g. a blur commit) changes
    // neither the revision nor the pending replay.
    handler.onCallEdit('K1ABC');
    expect(handler.editRevision, 1);
    expect(notifications, 1);

    handler.onExchangeEdit('59 001');
    expect(handler.editRevision, 2);
    expect(notifications, 2);
    handler.onExchangeEdit('59 001');
    expect(handler.editRevision, 2);
    expect(notifications, 2);

    handler.clear();
    expect(handler.editRevision, 3);
    expect(handler.hisCall, isEmpty);
    expect(handler.exchange, isEmpty);
    expect(notifications, 2, reason: 'programmatic clear is not a manual edit');
    handler.clear();
    expect(handler.editRevision, 4);
  });

  test(
    'composing query registration replaces by identity and unregisters once',
    () {
      final handler = ContestInputHandler();
      expect(handler.isQsoComposing, isFalse);

      final first = handler.registerQsoComposingQuery(() => true);
      expect(handler.isQsoComposing, isTrue);

      final second = handler.registerQsoComposingQuery(() => false);
      expect(handler.isQsoComposing, isFalse);

      // The stale console's handle must not remove the newer console's query.
      first();
      expect(handler.isQsoComposing, isFalse);
      second();
      expect(handler.isQsoComposing, isFalse);
      final third = handler.registerQsoComposingQuery(() => true);
      expect(handler.isQsoComposing, isTrue);
      third();
      expect(handler.isQsoComposing, isFalse);
    },
  );
}
