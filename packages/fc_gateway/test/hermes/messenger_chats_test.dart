import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/auth/client_record.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

/// A chat of a messenger, with the owner writing in it from an app.
void main() {
  late Lab lab;
  late FakeChannels whatsapp;
  late String id;

  setUp(() async {
    lab = await Lab.open();
    whatsapp = FakeChannels(id: 'whatsapp');
    lab.phone.runtime.attachChannels(whatsapp);
    final session = await lab.phone.runtime.sessions.create(
      const NewSession(
        requestId: 'chat',
        source: 'whatsapp',
        key: 'agent:default:whatsapp:direct:34600111222',
        chatId: '34600111222',
        chatType: 'direct',
        contactName: 'Ana',
      ),
      by: Principal.system,
    );
    id = session.id;
  });

  Future<(Talk, JsonMap)> open([Caller by = Caller.app]) async {
    final client = await lab.connect(caller: by);
    final answer = await client.call('session.resume', {'session_id': id});
    return (client, answer);
  }

  String told() => lab.model.requests.last.messages
      .where((message) => message.role.name == 'user')
      .last
      .text;

  Future<List<String>> sent() async {
    while (lab.phone.runtime.deliveries.open.isNotEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    return [for (final message in whatsapp.sent) message.text];
  }

  test('says where an answer can go, only for a chat of a messenger', () async {
    final (client, answer) = await open();
    expect(answer.object('info')?['deliver_to'], {
      'channel': 'whatsapp',
      'chat_type': 'direct',
      'name': 'Ana',
    });
    final own = await client.call('session.create');
    expect(own.object('info')!.containsKey('deliver_to'), isFalse);
  });

  test('a stranger whom everybody may be is one person to clients', () async {
    final stranger = await lab.phone.runtime.sessions.create(
      const NewSession(
        requestId: 'stranger',
        source: 'whatsapp',
        key: 'agent:default:whatsapp:stranger:34600333444',
        chatId: '34600333444',
        chatType: 'stranger',
        contactName: 'Zoe',
      ),
      by: Principal.owner,
    );
    final client = await lab.connect(caller: Caller.app);
    final answer = await client.call('session.resume', {
      'session_id': stranger.id,
    });
    expect(answer.object('info')?.object('deliver_to')?['chat_type'], 'direct');
  });

  test('takes that back when the messenger is gone', () async {
    final gone = await lab.phone.runtime.sessions.create(
      const NewSession(
        requestId: 'gone',
        source: 'signal',
        key: 'agent:default:signal:direct:1',
        chatId: '1',
        chatType: 'direct',
      ),
      by: Principal.system,
    );
    final client = await lab.connect();
    final answer = await client.call('session.resume', {'session_id': gone.id});
    expect(answer.object('info'), containsPair('deliver_to', null));
  });

  test('the answer stays here unless the client says otherwise', () async {
    final (client, _) = await open();
    lab.model
      ..says('Between us.')
      ..says('Good morning, Ana.');
    await client.ask(id, 'Who is she?');
    expect(told(), contains('Nothing of it is sent'));
    expect(await sent(), isEmpty);

    await client.ask(id, 'Greet her', more: {'deliver': true});
    expect(told(), contains('your answer to it is sent there'));
    expect(await sent(), ['Good morning, Ana.']);
    expect(whatsapp.sent.single.target.chatId, '34600111222');
  });

  test('sent twice, it is delivered once', () async {
    final (client, _) = await open();
    lab.model.says('Good morning, Ana.');
    final first = await client.submit(
      id,
      'Greet her',
      id: 'p1',
      more: {'deliver': true},
    );
    await client.endOf(first);
    await client.submit(id, 'Greet her', id: 'p1', more: {'deliver': true});
    expect(await sent(), hasLength(1));
  });

  test('what a client sends by itself goes to nobody else', () async {
    final (client, _) = await open();
    final refused = await client.refusalOf('prompt.submit', {
      'session_id': id,
      'text': 'Greet her',
      'submission_id': 'p1',
      'automatic': true,
      'deliver': true,
    });
    expect(refused.reason, 'permission_denied');
  });

  test('only a client that may approve can send to others', () async {
    final onThisPhone = Caller.of(
      lab.guest(canApprove: true).client!,
      isOnThisPhone: true,
    );
    for (final by in [lab.guest(canApprove: false), onThisPhone]) {
      final (client, _) = await open(by);
      final refused = await client.refusalOf('prompt.submit', {
        'session_id': id,
        'text': 'Greet her',
        'submission_id': 'p1',
        'deliver': true,
      });
      expect(refused.reason, 'permission_denied');
    }
    expect(lab.model.requests, isEmpty);

    final (client, _) = await open(lab.guest(canApprove: true));
    lab.model.says('Good morning, Ana.');
    await client.ask(id, 'Greet her', more: {'deliver': true});
    expect(await sent(), ['Good morning, Ana.']);
  });

  test('a chat of the app has nowhere to send to', () async {
    final (client, _) = await open();
    final own = await client.create();
    final refused = await client.refusalOf('prompt.submit', {
      'session_id': own,
      'text': 'hi',
      'submission_id': 'p1',
      'deliver': true,
    });
    expect(refused.reason, 'unsupported_control');
  });

  test('an answer that did not arrive says so in its row', () async {
    whatsapp.onSend = (_, _) async => const SendRefused('Blocked');
    final (client, _) = await open();
    lab.model.says('Good morning, Ana.');
    await client.ask(id, 'Greet her', more: {'deliver': true});
    await client.event('message.updated');
    final (_, again) = await open();
    final row = again.objects('messages').last;
    expect(row['content'], 'Good morning, Ana.');
    expect(row.object('display_metadata')?['delivery'], {
      'channel': 'whatsapp',
      'status': 'failed',
      'reason': 'Blocked',
    });
  });
}
