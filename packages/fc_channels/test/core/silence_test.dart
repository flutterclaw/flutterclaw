import 'package:test/test.dart';

import 'support/bench.dart';

/// What a group reads of an agent that has nothing to say.
void main() {
  Future<List<String>> after(String said) async {
    final bench = await Bench.open(
      rules: {
        'groups': {
          'g': {'enabled': true, 'require_mention': false},
        },
      },
    );
    bench.phone.model
      ..says(said)
      ..says('Second answer.');
    await bench.channel.receive('See you at eight', group: 'g');
    await bench.until(() => bench.phone.model.requests.isNotEmpty);
    await bench.channel.receive('And you, agent?', group: 'g');
    await bench.until(() => bench.texts.contains('Second answer.'));
    return bench.texts;
  }

  for (final said in const ['[SILENT]', '**[SILENT]**', '[SILENT].']) {
    test('nothing of $said', () async {
      expect(await after(said), ['Second answer.']);
    });
  }

  test('an answer without the sign that closes it', () async {
    expect(await after('I will be there.\n\n[SILENT]'), [
      'I will be there.',
      'Second answer.',
    ]);
  });
}
