import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/navigation/external_link_native.dart';

void main() {
  test('desktop builds cannot open or navigate browser tabs', () {
    final url = Uri.parse('https://github.com/example/ssb_runner');

    expect(openExternalUrl(url), isFalse);
    expect(navigateToUrl(url), isFalse);
  });
}
