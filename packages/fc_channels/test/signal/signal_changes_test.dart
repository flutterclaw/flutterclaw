import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../shared/changes.dart';
import 'fake_signal.dart';

void main() {
  late FakeSignal server;

  setUp(() async => server = await FakeSignal.start());
  tearDown(() => server.close());

  Future<Object> change(MessageChange change, [String text = '']) async => told(
    await changeIn(
      const SignalChannel().open(signalSetup(server.url)),
      const DeliveryTarget(channel: 'signal', chatId: friendUuid),
      change,
      text: text,
    ),
  );

  test('reacts to the message of its author, and takes it back', () async {
    const id = '1800000000000:$friendUuid';
    expect(await change(MessageChange.react(id, '👍')), ['👍']);
    await change(MessageChange.react(id, '', previous: '👍'));
    final [set, gone] = server.of('/v1/reactions/');
    expect(set.method, 'POST');
    expect(set.path, '/v1/reactions/$ownNumber');
    expect(set.json, {
      'recipient': friendUuid,
      'reaction': '👍',
      'target_author': friendUuid,
      'timestamp': 1800000000000,
    });
    expect(gone.method, 'DELETE');
    expect(gone.json, set.json);
  });

  test('corrects and deletes by the time of the message', () async {
    final now = DateTime.now();
    final edit = MessageChange.edit('1800000000000', at: now);
    expect(await change(edit, '**At 8**'), ['1800000000000']);
    expect(server.of('/v2/send').single.json, {
      'number': ownNumber,
      'recipients': [friendUuid],
      'message': '**At 8**',
      'text_mode': 'styled',
      'edit_timestamp': 1800000000000,
    });
    await change(MessageChange.delete(const ['1', '2'], at: now));
    final deleted = server.of('/v1/remote-delete/');
    expect(deleted.map((it) => it.method).toSet(), {'DELETE'});
    expect(deleted.map((it) => it.json), [
      {'recipient': friendUuid, 'timestamp': 1},
      {'recipient': friendUuid, 'timestamp': 2},
    ]);
  });

  test('does not call a change done that nobody got', () async {
    server.answer('/v2/send', 201, [
      {
        'timestamp': '1800000000001',
        'errors': {
          'recipients': [
            {'reason': 'IDENTITY_FAILURE'},
          ],
        },
      },
    ]);
    expect(
      await change(MessageChange.edit('1', at: DateTime.now()), 'At 8'),
      startsWith('refused: The safety number'),
    );
  });

  test('takes a word for no reaction', () async {
    expect(
      await change(MessageChange.react('1800000000000:$friendUuid', ':+1:')),
      startsWith('refused: The messenger does not have this reaction'),
    );
    expect(server.requests, isEmpty);
  });

  test('does not pretend that a late change works', () async {
    final old = DateTime.now().subtract(const Duration(hours: 25));
    expect(
      await change(MessageChange.edit('1', at: old), 'x'),
      startsWith('refused: The message is gone, or it is too late'),
    );
    expect(server.requests, isEmpty);
  });
}
