import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

void main() {
  test('ids round-trip', () {
    expect(ReplayContent.both.id, 'both');
    expect(ReplayContent.callOnly.id, 'call');
    expect(ReplayContent.exchangeOnly.id, 'exchange');
  });

  test('fromId resolves known ids', () {
    expect(ReplayContent.fromId('both'), ReplayContent.both);
    expect(ReplayContent.fromId('call'), ReplayContent.callOnly);
    expect(ReplayContent.fromId('exchange'), ReplayContent.exchangeOnly);
  });

  test('fromId falls back to the full replay', () {
    expect(ReplayContent.fromId('nope'), ReplayContent.both);
    expect(ReplayContent.fromId(null), ReplayContent.both);
  });
}
