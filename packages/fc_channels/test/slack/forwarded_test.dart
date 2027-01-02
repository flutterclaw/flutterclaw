import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/slack/slack_blocks.dart';
import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

import '../discord/support.dart';
import 'fake_slack.dart';
import 'phone.dart';

JsonMap _cell(String text) => {'type': 'raw_text', 'text': text};

final JsonMap _hotels = {
  'type': 'table',
  'rows': [
    [_cell('Hotel'), _cell('Price')],
    [
      {
        'type': 'rich_text',
        'elements': [
          {
            'type': 'rich_text_section',
            'elements': [
              {'type': 'text', 'text': 'Sol &\nMar'},
            ],
          },
        ],
      },
      {'type': 'raw_number', 'value': 80, 'text': '80'},
    ],
  ],
};

void main() {
  group('on a phone', () {
    test('the agent reads the file of a forwarded message', () async {
      final (phone, slack, socket) = await phoneWithSlack();
      slack.rest = (request) => request.path == '/files-pri/invoice.txt'
          ? Answer('80 euros'.codeUnits)
          : null;

      slack.deliver(
        socket,
        slackEvent(
          channel: 'D7',
          channelType: 'im',
          ts: ts(1),
          user: 'U7',
          text: 'What does this say?',
          more: {
            'attachments': [
              {
                'is_share': true,
                'author_name': 'Ben',
                'text': 'The invoice of March',
                'files': [
                  {
                    'id': 'F9',
                    'name': 'invoice.txt',
                    'mimetype': 'text/plain',
                    'size': 8,
                    'url_private_download':
                        '${slack.http}/files-pri/invoice.txt',
                  },
                ],
              },
            ],
          },
        ),
      );
      await phone.until(() => slack.api('chat.postMessage').isNotEmpty);

      expect(
        asked(phone),
        allOf(contains('invoice.txt'), contains('80 euros')),
      );
    });

    test('a forwarded file that cannot be had is named', () async {
      final (phone, slack, socket) = await phoneWithSlack();

      slack.deliver(
        socket,
        slackEvent(
          channel: 'D7',
          channelType: 'im',
          ts: ts(1),
          user: 'U7',
          text: '',
          more: {
            'attachments': [
              {
                'is_share': true,
                'fallback': '[no preview available]',
                'files': [
                  {'id': 'F9', 'name': 'invoice.pdf'},
                ],
              },
            ],
          },
        ),
      );
      await phone.until(() => slack.api('chat.postMessage').isNotEmpty);

      expect(asked(phone), contains('"invoice.pdf"'));
    });
  });

  group('the adapter', () {
    late FakeSlack slack;
    late RecordingLink link;
    late FakeSocket socket;

    setUp(() async {
      slack = await startSlack();
      link = RecordingLink();
      Running(
        slack.channel.open(
          setupWith({'bot_token': botToken, 'app_token': appToken}),
        ),
        link,
      );
      socket = await slack.socket();
      await link.onConnected;
    });

    Future<MessageReceived> receive({
      String text = '',
      Map<String, Object?> more = const {},
    }) async {
      slack.deliver(socket, slackEvent(text: text, more: more));
      return await link.event(0) as MessageReceived;
    }

    test('a file counts once, as one of the forwarded message', () async {
      const file = {'id': 'F1', 'name': 'a.txt'};
      const elsewhere = {
        'id': 'F3',
        'name': 'plan',
        'mode': 'external',
        'url_private': 'https://docs.example.com/1',
      };
      final event = await receive(
        text: 'Look',
        more: {
          'files': [
            file,
            elsewhere,
            {'id': 'F2', 'name': 'b.txt'},
          ],
          'attachments': [
            {
              'is_share': true,
              'author_name': 'Ben',
              'files': [
                file,
                elsewhere,
                {'id': 'F4', 'mode': 'tombstone'},
              ],
            },
            {
              'is_share': true,
              'files': [file],
            },
            {
              'title': 'A preview',
              'files': [
                {'id': 'F5', 'name': 'preview.txt'},
              ],
            },
          ],
        },
      );

      expect(event.files.map((it) => it.name), ['b.txt', 'a.txt']);
      expect(event.text, 'Look');
      expect(
        [for (final it in event.forwarded) (it.authorName, it.text)],
        [
          ('Ben', '[file: plan https://docs.example.com/1]\n[file: ?]'),
          (null, ''),
        ],
      );
    });

    test('a pasted table is what the sender says', () async {
      for (final more in [
        {
          'blocks': [_hotels],
        },
        {
          'attachments': [
            {
              'id': 1,
              'fallback': '[no preview available]',
              'blocks': [_hotels],
            },
          ],
        },
      ]) {
        final before = link.events.length;
        slack.deliver(socket, slackEvent(text: 'Which one?', more: more));
        final event = await link.event(before) as MessageReceived;

        expect(event.text, 'Which one?\nHotel | Price\nSol & Mar | 80');
        expect(event.forwarded, isEmpty);
      }
    });

    test('a table of somebody else is never what the sender says', () async {
      final event = await receive(
        text: 'Which one?',
        more: {
          'attachments': [
            {
              'is_share': true,
              'author_name': 'Ben',
              'text': 'Prices &amp; more',
              'message_blocks': [
                {
                  'message': {
                    'blocks': [_hotels],
                  },
                },
              ],
            },
            {
              'is_app_unfurl': true,
              'blocks': [_hotels],
            },
          ],
        },
      );

      expect(event.text, 'Which one?');
      expect(
        event.forwarded.single.text,
        'Prices & more\nHotel | Price\nSol & Mar | 80',
      );
    });

    test('a message of an app that has only blocks is read', () async {
      final event = await receive(
        more: {
          'bot_id': 'B9',
          'blocks': [
            {
              'type': 'header',
              'text': {'type': 'plain_text', 'text': 'Build <7>'},
            },
            {
              'type': 'section',
              'text': {'type': 'mrkdwn', 'text': 'for <@UBOT|claw>'},
              'fields': [
                {'type': 'mrkdwn', 'text': '<https://example.com|Log>'},
              ],
            },
            {'type': 'divider'},
            {
              'type': 'rich_text',
              'elements': [
                {
                  'type': 'rich_text_list',
                  'style': 'ordered',
                  'elements': [
                    {
                      'type': 'rich_text_section',
                      'elements': [
                        {'type': 'text', 'text': 'see '},
                        {'type': 'link', 'url': 'https://example.com/?a=1&b=2'},
                      ],
                    },
                  ],
                },
              ],
            },
          ],
        },
      );

      expect(
        event.text,
        'Build <7>\nfor \n[Log](https://example.com)\n'
        '1. see https://example.com/?a=1&b=2',
      );
      expect(event.sender.isBot, isTrue);
    });

    test('the token goes only to where Slack keeps files', () async {
      var given = '';
      slack.rest = (request) => request.path == '/api/files.info'
          ? Answer({
              'ok': true,
              'file': {'url_private': given},
            })
          : const Answer([1]);
      for (final path in [
        '/api/auth.revoke',
        '/files-pri/../api/auth.revoke',
        '/files-pri/%2e%2e/api/auth.revoke',
        '/files-pri/..%2Fapi/auth.revoke',
        r'/files-pri/..%5capi/auth.revoke',
        '/files-pri/..;x/api/auth.revoke',
        '/files-private/x',
      ]) {
        given = '${slack.http}$path';
        final before = link.events.length;
        slack.deliver(
          socket,
          slackEvent(
            more: {
              'files': [
                {'id': 'F1', 'url_private': given},
              ],
            },
          ),
        );
        final event = await link.event(before) as MessageReceived;

        await expectLater(
          event.files.single.open(CancelToken()).drain<void>(),
          throwsA(isA<Exception>()),
          reason: path,
        );
      }
      expect({
        for (final request in slack.requests)
          if (!request.path.startsWith('/api/') ||
              request.path.contains('revoke'))
            request.path,
      }, isEmpty);
    });

    test('a wrong address in a message is looked up', () async {
      slack.rest = (request) => switch (request.path) {
        '/api/files.info' => Answer({
          'ok': true,
          'file': {'url_private': '${slack.http}/files-pri/a'},
        }),
        '/files-pri/a' => const Answer([1]),
        _ => null,
      };
      final event = await receive(
        more: {
          'files': [
            {'id': 'F1', 'url_private': 'https://evil.example.com/steal'},
          ],
        },
      );

      expect(
        await event.files.single
            .open(CancelToken())
            .expand((it) => it)
            .toList(),
        [1],
      );
    });
  });

  test('a long table is cut between its rows, and says so', () {
    final text = tablesIn([
      {
        'type': 'table',
        'rows': [
          for (var i = 0; i < 100; i++) [_cell('$i'), _cell('x' * 96)],
        ],
      },
    ]);

    expect(text.length, lessThan(slackTableLimit + 100));
    expect(text, endsWith('xx\n[The rest of the table is left out]'));
  });
}
