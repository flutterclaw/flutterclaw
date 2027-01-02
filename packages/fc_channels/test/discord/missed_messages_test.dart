import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'fake_discord.dart';
import 'phone.dart';
import 'support.dart';

/// What was written while the phone had no connection to Discord.
void main() {
  late FakeDiscord discord;
  late TestRuntime phone;
  late LocalChannelHub hub;
  final kept = <JsonMap>[];

  const reading = '/api/channels/42/messages';

  setUp(() async {
    kept.clear();
    discord = await discordThat(
      (request) => request.method == 'GET' && request.path == reading
          ? Answer(kept.reversed.toList())
          : null,
    );
    phone = await TestRuntime.open(tearDown: addTearDown);
    hub = await connect(phone, discord);
  });

  /// Answers one message, after which the chat is known.
  Future<void> talk() async {
    discord.dispatch(discord.sockets.last, 'MESSAGE_CREATE', 2, written('Hi'));
    await phone.until(() => discord.posts('42').length == 1);
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
  }

  Future<void> restart() async {
    await phone.crash();
    await hub.close();
    hub = await connect(phone, discord);
  }

  test('is answered after the start, and what was answered is not', () async {
    await talk();
    kept.addAll([
      written('Hi'),
      written('Remind me to call Ben', id: '777'),
      written('at nine', id: '778'),
    ]);
    await restart();
    await phone.until(() => phone.model.requests.length == 2);
    expect(asked(phone), contains('Remind me to call Ben\nat nine'));
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    await restart();
    await phone.until(() => discord.calls('GET', reading).length == 2);
    discord.dispatch(
      discord.sockets.last,
      'MESSAGE_CREATE',
      2,
      written('Thanks', id: '779'),
    );
    await phone.until(() => phone.model.requests.length == 3);
    expect(asked(phone), contains('Thanks'));
  });

  test('comes before what is written now', () async {
    await talk();
    kept.add(written('first', id: '777'));
    final known = discord.rest!;
    discord.rest = (request) {
      // Something new arrives while the old is being fetched.
      if (request.path == reading) {
        discord.dispatch(
          discord.sockets.last,
          'MESSAGE_CREATE',
          2,
          written('second', id: '780'),
        );
      }
      return known(request);
    };
    await restart();
    await phone.until(() => asked(phone).contains('second'));
    // Together as one prompt, in the order in which they were written.
    expect(asked(phone), contains('first\nsecond'));
  });

  test('in a group counts as written in the group', () async {
    discord.dispatch(
      await discord.socket(),
      'MESSAGE_CREATE',
      2,
      written('<@1000> hi', channel: 'C1', guild: 'G1'),
    );
    await phone.until(() => discord.posts('C1').length == 1);
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    final known = discord.rest!;
    discord.rest = (request) =>
        request.method == 'GET' && request.path == '/api/channels/C1/messages'
        ? Answer([
            // Without the server, which Discord leaves out here.
            written('<@1000> when is dinner?', id: '778', channel: 'C1'),
            written('I am hungry', id: '777', channel: 'C1'),
          ])
        : known(request);
    await restart();
    await phone.until(() => discord.posts('C1').length == 2);
    expect(asked(phone), contains('from a group'));
    expect(asked(phone), contains('Ada: I am hungry'));
    expect(phone.model.requests, hasLength(2));
  });

  test('nothing is fetched while no chat is known', () async {
    await restart();
    expect(
      discord.requests.where((request) => request.path.contains('messages')),
      isEmpty,
    );
  });

  test('a chat that could not be read is not taken for read', () async {
    await talk();
    final known = discord.rest!;
    discord.rest = (request) =>
        request.path == reading && request.method == 'GET'
        ? const Answer({}, status: 500)
        : known(request);
    await restart();
    discord.dispatch(
      discord.sockets.last,
      'MESSAGE_CREATE',
      2,
      written('New', id: '800'),
    );
    await phone.until(() => phone.model.requests.length == 2);
    await phone.until(() => phone.runtime.sessions.active.isEmpty);
    discord.rest = known;
    kept.addAll([
      written('Remind me to call Ben', id: '777'),
      written('New', id: '800'),
    ]);
    await restart();
    await phone.until(() => phone.model.requests.length == 3);
    expect(asked(phone), contains('Remind me to call Ben'));
    expect(asked(phone), isNot(contains('New')));
  });
}
