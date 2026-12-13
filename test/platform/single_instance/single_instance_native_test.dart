import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/single_instance/single_instance_native.dart';
import 'package:ssb_runner/platform/single_instance/single_instance_state.dart';

void main() {
  test('native builds accept the bridge without touching it', () {
    var shutdownCalled = false;
    expect(
      () => installSingleInstanceHandlers(
        shutdown: () async => shutdownCalled = true,
        offerChallenge: (_) => true,
      ),
      returnsNormally,
    );
    expect(shutdownCalled, isFalse);
  });

  test('reporting a state is a no-op without a waiting tab', () {
    expect(
      () => setSingleInstanceState(SingleInstanceState.training),
      returnsNormally,
    );
  });
}
