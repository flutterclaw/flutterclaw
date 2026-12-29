import 'dart:async';

import 'package:fc_runtime/src/services/delivery/local_deliveries.dart';
import 'package:fc_runtime/src/store/message_store.dart' show MessageDraft;

import '../support/tool_fixture.dart';

/// Reacting to messages in a messenger, and correcting and deleting one's own.
void main() {
  late ToolFixture fixture;
  late FakeChannels messenger;
  late String chat;
  late String app;
  late int question;

  /// What somebody wrote in [session], which the messenger calls [id].
  int wrote(String session, String text, {String? id}) =>
      fixture.kernel.store.messages.append(
        session,
        MessageDraft(
          role: 'user',
          at: fixture.kernel.now,
          text: text,
          externalId: id,
        ),
      );

  String direct(String id, {String? contact}) => fixture.session(
    source: 'telegram',
    chatId: id,
    chatType: 'direct',
    key: 'agent:default:telegram:direct:$id',
    contact: contact,
  );

  setUp(() {
    fixture = ToolFixture.create();
    messenger = FakeChannels();
    fixture.kernel.channels = messenger;
    final deliveries = fixture.kernel.deliveries as LocalDeliveries..start();
    addTearDown(deliveries.stop);
    chat = direct('42', contact: 'Ana');
    app = fixture.session();
    question = wrote(chat, 'What about dinner?', id: '900');
  });

  Future<ToolResult> call(
    JsonMap arguments, {
    String? from,
    Principal by = ownerDm,
  }) => fixture.call(
    'send_message',
    arguments,
    CallOptions(sessionId: from ?? chat, by: by),
  );

  Future<ToolResult> inApp(JsonMap arguments) =>
      call(arguments, from: app, by: owner);

  /// The id the agent hears of when it sends [text] to the chat with Ana.
  Future<String> send(String text, {List<String> ids = const ['7']}) async {
    messenger.onSend = (_, _) async => SendSucceeded(ids);
    final result = await inApp({'target': 'telegram:42', 'message': text});
    await fixture.kernel.deliveries.outcomeOf(
      result.data.requireStr('delivery_id'),
      within: const Duration(seconds: 5),
    );
    fixture.gate.requests.clear();
    return RegExp(r'delete: (\w+)\.').firstMatch(result.text)![1]!;
  }

  MessageChange? changed() => messenger.sent.last.change;

  group('in the chat that is being answered', () {
    test('reacts to the message without asking', () async {
      wrote(chat, 'Typed in the app');
      messenger.onSend = (_, _) async => const SendSucceeded(['👍']);
      final result = await call({'action': 'react', 'reaction': '👍'});
      expect(result.isError, isFalse, reason: result.text);
      expect(fixture.gate.requests, isEmpty);
      expect(changed()!.act, MessageAct.react);
      expect(changed()!.ids, ['900']);
      expect(changed()!.sign, '👍');
      expect(messenger.sent.single.target.chatId, '42');
      expect(messenger.sent.single.isApproved, isTrue);
    });

    test('takes a reaction back, and says which one stood there', () async {
      messenger.onSend = (_, _) async => const SendSucceeded(['🤣']);
      final result = await call({'action': 'react', 'reaction': '😂'});
      expect(result.text, contains('🤣'));
      await call({'action': 'react', 'reaction': ''});
      expect(changed()!.sign, isEmpty);
      expect(changed()!.previous, '🤣');
      await call({'action': 'react', 'reaction': '👍'});
      expect(changed()!.previous, isNull, reason: 'it was taken away');
    });

    test('takes one back that still waits to go out', () async {
      messenger.isOnline = false;
      await call({'action': 'react', 'reaction': '👍'});
      await call({'action': 'react', 'reaction': ''});
      messenger.isOnline = true;
      await pumpEventQueue();
      expect(
        messenger.sent.map((it) => (it.change!.sign, it.change!.previous)),
        [('👍', null), ('', '👍')],
      );
    });

    test('corrects and deletes what the agent sent there', () async {
      final id = await send('See you at 7');
      await call({'action': 'edit', 'message_id': id, 'message': 'At 8'});
      expect(changed()!.act, MessageAct.edit);
      expect(changed()!.ids, ['7']);
      expect(messenger.sent.last.text, 'At 8');
      await call({'action': 'delete', 'message_id': id});
      expect(changed()!.act, MessageAct.delete);
      expect(fixture.gate.requests, isEmpty);
    });

    test('touches and shows no other chat', () async {
      final other = direct('43', contact: 'Bea');
      final theirs = wrote(other, 'Secret', id: '901');
      final own = await send('See you');
      for (final arguments in [
        {'action': 'react', 'reaction': '👍', 'message_id': 'm$theirs'},
        {'action': 'list', 'target': 'telegram:43'},
      ]) {
        final result = await call(arguments);
        expect(result.isError, isTrue);
        expect(result.text, contains('the chat you are answering'));
      }
      final result = await call({
        'action': 'delete',
        'message_id': own,
      }, from: other);
      expect(result.text, contains('the chat you are answering'));
      expect(messenger.sent, hasLength(1));
    });
  });

  test('elsewhere asks with a card that shows the message', () async {
    final id = await send('See you at 7');
    await inApp({'action': 'edit', 'message_id': id, 'message': 'At 8'});
    await inApp({'action': 'delete', 'message_id': id});
    await inApp({
      'action': 'react',
      'message_id': 'm$question',
      'reaction': '👍',
    });
    final cards = [for (final request in fixture.gate.requests) request.action];
    expect(cards.map((card) => card.action), [
      'To: Ana (telegram:42)\n'
          'Message until now: See you at 7\nNew text: At 8',
      'To: Ana (telegram:42)\nDelete for everybody: At 8',
      'To: Ana (telegram:42)\nReact with 👍 to: What about dinner?',
    ]);
    expect(cards.map((card) => card.scope).toSet(), {'telegram:42'});
    expect(cards.map((card) => card.facts.operation), [
      'edit', 'delete', 'react', //
    ]);
  });

  test('a card shows the message as it stands now', () async {
    final id = await send('See you at 7');
    await inApp({'action': 'edit', 'message_id': id, 'message': 'At 8'});
    await inApp({'action': 'edit', 'message_id': id, 'message': 'At 9'});
    expect(
      fixture.gate.requests.last.action.action,
      contains('Message until now: At 8\nNew text: At 9'),
    );
    await inApp({'action': 'delete', 'message_id': id});
    expect(
      fixture.gate.requests.last.action.action,
      endsWith('Delete for everybody: At 9'),
    );
  });

  test('what is deleted cannot be corrected or deleted again', () async {
    final id = await send('See you at 7');
    await call({'action': 'delete', 'message_id': id});
    for (final action in ['edit', 'delete']) {
      final result = await call({
        'action': action,
        'message_id': id,
        'message': 'At 8',
      });
      expect(result.isError, isTrue);
      expect(result.text, contains('deleted already'));
    }
    expect(messenger.sent, hasLength(2));
  });

  test('a bot that takes the place of another counts anew', () async {
    final before = await send('Old', ids: ['7']);
    await call({'action': 'delete', 'message_id': before});
    fixture.clock.advance(const Duration(minutes: 1));
    final id = await send('New', ids: ['7']);
    await call({'action': 'edit', 'message_id': id, 'message': 'Newer'});
    expect(changed()!.act, MessageAct.edit);
    final list = await call({'action': 'list', 'target': 'telegram:42'});
    expect(list.text, contains('- $id (yours): Newer'));
    expect(list.text, isNot(contains(before)));
  });

  test('a card without an id says that it is about the question', () async {
    await fixture.configure({
      'approvals': {
        'tools': {'send_message': 'ask'},
      },
    });
    await call({'action': 'react', 'reaction': '👍'});
    expect(
      fixture.gate.requests.single.action.action,
      'React with 👍 to: the message that is being answered',
    );
  });

  test('a reaction is no text that a card cuts short', () async {
    final result = await call({'action': 'react', 'reaction': 'words ' * 30});
    expect(result.text, contains('single emoji'));
    expect(messenger.sent, isEmpty);
  });

  test('a rule against a chat holds for its messages', () async {
    final id = await send('See you');
    await fixture.configure({
      'approvals': {
        'tools': {'send_message(target=telegram:42)': 'deny'},
      },
    });
    final result = await inApp({'action': 'delete', 'message_id': id});
    expect(result.wasExecuted, isFalse);
    expect(messenger.sent, hasLength(1));
  });

  test('never changes messages of others, nor of other agents', () async {
    final id = await send('See you');
    for (final (arguments, reason) in [
      ({'action': 'delete', 'message_id': 'm$question'}, 'sent yourself'),
      ({'action': 'edit', 'message_id': 'm$question'}, 'sent yourself'),
      ({'action': 'react', 'message_id': id}, 'messages of others'),
      ({'action': 'delete', 'message_id': '900'}, 'no message'),
      ({'action': 'delete', 'message_id': 'm99999'}, 'no message'),
      ({'action': 'delete', 'message_id': '%'}, 'no message'),
      ({'action': 'delete'}, 'message_id'),
      ({'action': 'react', 'reaction': '👍'}, 'message_id'),
    ]) {
      final result = await inApp(arguments);
      expect(result.isError, isTrue, reason: '$arguments');
      expect(result.text, contains(reason));
    }
    fixture.kernel.store.execute(
      "UPDATE sessions SET profile_name = 'other' WHERE id = '$app'",
    );
    final result = await call({'action': 'delete', 'message_id': id});
    expect(result.text, contains('no message'));
    expect(messenger.sent, hasLength(1));
  });

  test('says when a message cannot be corrected', () async {
    final long = await send('Long', ids: ['7', '8']);
    final edit = {'action': 'edit', 'message_id': long, 'message': 'x'};
    expect((await call(edit)).text, contains('several parts'));
    await call({'action': 'delete', 'message_id': long});
    expect(changed()!.ids, ['7', '8']);

    messenger.isOnline = false;
    final result = await inApp({'target': 'telegram:42', 'message': 'Later'});
    final waiting = result.data.requireStr('delivery_id').substring(0, 10);
    expect(
      (await call({'action': 'delete', 'message_id': waiting})).text,
      contains('has not arrived'),
    );
  });

  test('says what a messenger cannot do', () async {
    messenger.abilities = {MessageAct.react};
    final id = await send('See you');
    final result = await call({'action': 'delete', 'message_id': id});
    expect(result.isError, isTrue);
    expect(result.text, contains('telegram cannot do that'));
  });

  test('lists the messages of a chat as text of others', () async {
    fixture.clock.advance(const Duration(minutes: 1));
    final first = await send('See you at 7', ids: ['7']);
    final second = await send('Bring wine', ids: ['8']);
    await call({'action': 'edit', 'message_id': first, 'message': 'At 8'});
    await call({'action': 'delete', 'message_id': second});
    final result = await call({'action': 'list', 'target': 'telegram:42'});
    expect(result.text, startsWith('<untrusted_tool_result'));
    expect(result.text, contains('- m$question (theirs): What about dinner?'));
    expect(result.text, contains('- $first (yours): At 8'));
    expect(result.text, isNot(contains('wine')));
  });

  test(
    'a reaction that fails is told to the agent and to nobody else',
    () async {
      messenger.onSend = (_, _) async => const SendRefused('Only 👍 there.');
      final result = await call({'action': 'react', 'reaction': '🦖'});
      expect(result.isError, isTrue);
      expect(result.text, contains('Only 👍 there.'));
      expect(fixture.kernel.deliveries.open, isEmpty);
      expect(fixture.host.notifier.visible, isEmpty);
    },
  );

  test('a deletion that was cut off is not done twice', () async {
    final id = await send('See you');
    final held = Completer<SendOutcome>();
    messenger.onSend = (_, _) => held.future;
    unawaited(call({'action': 'delete', 'message_id': id}));
    await pumpEventQueue();
    expect(messenger.sent, hasLength(2));
    // The process dies here, and another one starts.
    final next = LocalDeliveries(fixture.kernel)..start();
    addTearDown(next.stop);
    await pumpEventQueue();
    expect(next.open.single.status, DeliveryStatus.unknown);
    expect(messenger.sent, hasLength(2));
    expect(
      fixture.host.notifier.visible.values.single.title,
      'A message may still be there unchanged',
    );
    held.complete(const SendSucceeded([]));
  });

  test('a file gets the type that lets a messenger play it', () async {
    void put(String name, List<int> bytes) =>
        fixture.file(name).writeAsBytesSync(bytes);
    put('voice.ogg', [...'OggS'.codeUnits, 0, 2, 0]);
    put('song.mp3', [0, 0, 1, 2]);
    put('memo.m4a', [0, 0, 0, 24, ...'ftypisom'.codeUnits, 0]);
    put('clip.mp4', [0, 0, 0, 24, ...'ftypisom'.codeUnits, 0]);
    put('paper.pdf', '%PDF-1.7\n'.codeUnits);
    put('thing.xyz', [0, 1, 2]);
    await inApp({
      'target': 'telegram:42',
      'files': [
        'voice.ogg', 'song.mp3', 'memo.m4a', 'clip.mp4', 'paper.pdf',
        'thing.xyz', //
      ],
    });
    await pumpEventQueue();
    expect(messenger.sent.single.media.map((part) => part.mimeType), [
      'audio/ogg',
      'audio/mpeg',
      'audio/mp4',
      'video/mp4',
      'application/pdf',
      'application/octet-stream',
    ]);
  });
}
