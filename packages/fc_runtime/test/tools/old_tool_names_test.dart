import 'package:fc_runtime/src/tools/old_tool_names.dart';

import 'support/tool_fixture.dart';

void main() {
  const known = [
    'web_extract', 'browser_view', 'send_message', 'camera', 'health', //
    'activity', 'notify', 'patch', 'read_file',
  ];

  for (final (old, now) in [
    ('web_fetch', 'web_extract'),
    ('message', 'send_message'),
    ('camera_take_photo', 'camera with action=take or action=snap'),
    ('get_health_data', 'health with action=summary, activity'),
    ('send_notification', 'notify'),
    ('read_file', null),
    ('no_such_tool', null),
  ]) {
    test('$old is ${now ?? 'nothing else'} now', () {
      expect(newNameOf(old, known), now);
    });
  }

  test('a call by the old name is told the new one', () async {
    final fixture = ToolFixture.create();
    final result = await fixture.call('web_fetch', {
      'url': 'https://news.test/',
    });
    expect(result.wasExecuted, isFalse);
    expect(result.text, contains('It is called web_extract now.'));
    expect(result.text, isNot(contains('Similar')));
  });

  test('a task tells which of its names are old', () {
    expect(
      oldNamesIn(
        'Open the message with web_fetch, then send_notification and patch it '
        'with my_own_word',
        () => known,
      ),
      {'web_fetch': 'web_extract', 'send_notification': 'notify'},
    );
    expect(oldNamesIn('Nothing', () => throw StateError('asked')), isEmpty);
  });
}
