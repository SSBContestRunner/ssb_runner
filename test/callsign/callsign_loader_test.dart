import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loads the bundled callsign list into the shared pool', () async {
    final loader = CallsignLoader();
    expect(loader.callSigns, isEmpty);

    await loader.loadCallsigns();

    expect(loader.callSigns, isNotEmpty);
    expect(loader.callSigns, contains('2E0AMO'));
    expect(
      loader.callSigns.every((callsign) => !callsign.contains('\n')),
      isTrue,
      reason: 'LineSplitter must strip the line endings',
    );
  });
}
