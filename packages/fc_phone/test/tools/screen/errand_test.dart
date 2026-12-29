import 'dart:convert';

import 'package:test/test.dart';

import 'errand.dart';
import 'screen_kit.dart';

/// What an errand through two apps costs. `performance.md` has the numbers.
void main() {
  test('an errand through two apps takes a few calls', () async {
    final kit = ScreenKit().kit;
    final errand = Errand(kit.phone);
    var written = 0;
    var told = 0;
    // Every answer of the model reads all that was said before.
    var read = 0;
    for (final call in Errand.calls) {
      final result = await kit.call('screen', call);
      expect(result.isError, isFalse, reason: result.text);
      expect(result.text, isNot(contains('was not done')));
      written += jsonEncode(call).length;
      told += result.text.length;
      read += written + told;
    }
    expect(errand.isDone, isTrue);
    expect(Errand.calls, hasLength(4));
    printOnFailure('$written written, $told told, $read read');
    expect(told, lessThan(2400));
    expect(read, lessThan(7600));
    // This goes along with every request.
    final it = kit.tools.tools.single.descriptor;
    expect(
      jsonEncode(it.parameters).length + it.description.length,
      lessThan(3700),
    );
  });
}
