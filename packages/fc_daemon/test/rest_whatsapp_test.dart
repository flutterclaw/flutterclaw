import 'package:fc_core/fc_core.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import 'support/moved_phone.dart';

/// Version 1 had WhatsApp and 2.0.0 had not. Whoever takes it up again finds
/// everything as it was.
void main() {
  final account = FakeWhatsApp.sample;
  final own = account.id.value;

  /// What version 1 called the same chat when WhatsApp did.
  final other = account.aliases.single.value;
  late FakeWhatsApp client;
  setUp(() => client = FakeWhatsApp(account: account));

  /// The phone after the second move, whose only chat had these [names].
  Future<MovedPhone> moved({List<String>? names}) async {
    final phone = MovedPhone('moved')
      ..hadOnlyWhatsApp(account.number, names: names ?? [other]);
    await phone.moveRest();
    return phone;
  }

  /// Links the phone as if there was no old link.
  Future<void> linkAnew(LocalNode node, [JsonMap settings = const {}]) async {
    client.account = null;
    final done = node.channels
        .link('whatsapp', const LinkByQr(), settings: settings)
        .drain<void>();
    await client.linkAsked;
    client.finishLink();
    await done;
    await client.connected;
  }

  DeliveryTarget? targetOf(LocalNode node, String id) =>
      node.runtime.cron.find(id)!.deliver;

  test('the chat with oneself goes on, by whichever name', () async {
    for (final names in [
      [own],
      [other],
      [own, other],
      [other, own],
    ]) {
      client = FakeWhatsApp(account: account);
      final phone = await moved(names: names);
      final model = ScriptedModel()..says('I am back');
      final node = await phone.startWithWhatsApp(client, model: model);
      await node.version1WhatsApp!.accept();
      await client.connected;
      await client.ownerWrites('Do you remember?');
      await until(() => client.sent.isNotEmpty);
      expect(client.sent.single.chat.value, own);

      final sessions = node.runtime.sessions;
      final session = sessions.findByKey('agent:default:whatsapp:direct:$own')!;
      expect(session.chatId, own);
      String firstOf(String id) => sessions
          .messages(id, const MessageQuery(limit: 10))
          .messages
          .first
          .text;
      // What the fixture calls the conversation that was the last one.
      final last = names.length == 1 ? 'telegram:100' : 'discord:9001';
      expect(firstOf(session.id), 'Hello from $last');
      if (names.length > 1) {
        final before = sessions.search('"telegram:100"').single.session;
        expect(before.chatId, own);
        expect(sessions.resolve(before.id), session.id);
      }
    }
  });

  test('nobody hears that it has to be linked again, if the old link is '
      'there', () async {
    const kind = MigrationNoticeKind.channelUnsupported;
    for (final isThere in [true, false]) {
      final phone = MovedPhone('moved')
        ..hadOnlyWhatsApp(account.number, names: [other])
        ..hadSaid(kind, {'channel': 'whatsapp'});
      if (!isThere) phone.whatsAppLink.deleteSync(recursive: true);
      await phone.moveRest();
      expect(
        phone.report.whole.notices.where((it) => it.kind == kind),
        hasLength(isThere ? 0 : 1),
      );
    }
  });

  test('results go there again once the old link is taken up', () async {
    final phone = await moved();
    final node = await phone.startWithWhatsApp(client);
    expect(targetOf(node, 'morning'), isNull);
    await node.version1WhatsApp!.accept();
    await until(() => targetOf(node, 'morning') != null);
    final target = targetOf(node, 'morning')!;
    expect((target.channel, target.chatId), ('whatsapp', own));
    expect(
      node.runtime.cron.find('morning')!.lastChange!.by,
      Principal.system.id,
      reason: 'the user has not changed it',
    );
  });

  test('only of routines that nobody has changed', () async {
    final phone = await moved();
    final node = await phone.startWithWhatsApp(client);
    final cron = node.runtime.cron;
    await cron.save(cron.find('morning')!.copyWith(name: 'My morning'));
    await node.version1WhatsApp!.accept();
    await until(() => targetOf(node, 'monday') != null);
    expect(targetOf(node, 'morning'), isNull);
  });

  test('not while somebody else could read them', () async {
    final phone = await moved();
    final node = await phone.startWithWhatsApp(client);
    // The same number, which is the one of the agent now.
    await linkAnew(node, {'mode': 'number'});
    await pumpEventQueue();
    expect(targetOf(node, 'morning'), isNull);
  });

  test('with a number for the agent, once only the user is let in', () async {
    const user = '34655555555@s.whatsapp.net';
    for (final (people, isSent) in [
      ([user], true),
      ([user, '34666666666@s.whatsapp.net'], false),
    ]) {
      client = FakeWhatsApp(account: account);
      final phone = MovedPhone('moved')
        ..hadOnlyWhatsApp(account.number, names: [user])
        ..changeOld({
          'channels': {
            'whatsapp': {
              'self_chat_mode': false,
              'allow_from': [user],
            },
          },
        });
      await phone.moveRest();
      final node = await phone.startWithWhatsApp(client);
      await linkAnew(node, {'mode': 'number'});
      await pumpEventQueue();
      expect(targetOf(node, 'morning'), isNull);
      await node.channels.configure(
        'whatsapp',
        settings: {'allow_from': people},
      );
      await pumpEventQueue();
      expect(targetOf(node, 'morning')?.chatId, isSent ? user : null);
    }
  });

  test('with a number to which everybody could write, once the user is '
      'known', () async {
    const user = '34655555555@s.whatsapp.net';
    const other = '34666666666@s.whatsapp.net';
    for (final names in [
      [user],
      [user, other],
    ]) {
      client = FakeWhatsApp(account: account);
      final phone = MovedPhone('moved')
        ..hadOnlyWhatsApp(account.number, names: names)
        ..changeOld({
          'channels': {
            'whatsapp': {
              'self_chat_mode': false,
              'dm_policy': 'open',
              'allow_from': <String>[],
            },
          },
        });
      await phone.moveRest();
      final node = await phone.startWithWhatsApp(client);
      await node.version1WhatsApp!.accept();
      await client.connected;
      await pumpEventQueue();
      final isOnly = names.length == 1;
      expect(
        node.channels.settingsOf('whatsapp')['allow_from'],
        isOnly ? [user] : null,
      );
      expect(
        node.channels.channels
            .singleWhere((it) => it.id == 'whatsapp')
            .unclaimed,
        isOnly ? [user] : [other, user],
      );
      if (!isOnly) {
        expect(targetOf(node, 'morning'), isNull);
        await node.channels.configure(
          'whatsapp',
          settings: {
            'owners': [user],
          },
        );
      }
      await until(() => targetOf(node, 'morning')?.chatId == user);
    }
  });

  test('also with a new link, and after the app has ended', () async {
    final phone = await moved();
    await (await phone.startWithWhatsApp(client)).close();
    client = FakeWhatsApp();
    final node = await phone.startWithWhatsApp(client);
    expect(targetOf(node, 'morning'), isNull);
    await linkAnew(node);
    await until(() => targetOf(node, 'morning') != null);
  });
}
