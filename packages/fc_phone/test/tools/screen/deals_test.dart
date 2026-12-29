import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../web/tool_kit.dart';
import 'screen_kit.dart';

/// What the user is asked about before a button is pressed.
void main() {
  late ScreenKit kit;
  setUp(() => kit = ScreenKit());

  final send = button(9, 'Send', x: 950, y: 2200);
  ScreenElement name(String text) => ScreenElement(
    id: 1,
    kind: 'text',
    x: 400,
    y: 100,
    text: text,
    resource: 'conversation_contact_name',
  );
  List<ScreenElement> chat(String who, [String? text]) => [
    name(who),
    field(2, 'Message', text: text, isFocused: true),
    send,
  ];

  Future<ToolResult> open(List<ScreenElement> elements) {
    kit.screen.view = page(elements);
    return kit.call('open_app', {'app': 'Chat', 'task': 'Write'});
  }

  Future<ToolActionSummary> ask(String action, String find) =>
      kit.kit.card('screen', {'action': action, 'find': find}, id: 'c1');
  Future<ToolResult> press(String action, String find) =>
      kit.kit.call('screen', {'action': action, 'find': find}, id: 'c1');

  group('sending', () {
    test('to somebody new is asked about, and then not again', () async {
      await open(chat('Vera', 'I am late'));
      final tapped = await kit.call('tap', {'find': 'Send'});
      expect(tapped.isError, isTrue);
      expect(tapped.text, contains('Use the action send'));
      final card = await ask('send', 'Send');
      expect(card.action, startsWith('Send something in “Chat”'));
      expect(card.action, contains('“Vera”'));
      expect(card.action, contains('I am late'));
      expect(
        card.explanation,
        startsWith(
          'It is sent to the person or company on this page, in your name.',
        ),
      );
      expect(card.grants, {
        'send com.chat Vera': 'writing to “Vera” in “Chat”',
      });
      expect((await press('send', 'Send')).isError, isFalse);
      expect((await kit.call('tap', {'find': 'Send'})).isError, isFalse);
      expect(kit.deeds, ['open com.chat', 'tap 9', 'tap 9']);
      // Somebody else is another question.
      kit.screen.view = page(chat('Bob', 'I am late'));
      expect((await kit.call('tap', {'find': 'Send'})).isError, isTrue);
    });

    test('does not go to another chat or with another text', () async {
      for (final after in [chat('Bob', 'Hi'), chat('Vera', 'Pay me')]) {
        await open(chat('Vera', 'Hi'));
        await ask('send', 'Send');
        kit.screen.view = page(after);
        final sent = await press('send', 'Send');
        expect(sent.text, contains('says something else than when'));
      }
      expect(kit.deeds.where((it) => it.startsWith('tap')), isEmpty);
    });

    test('in the notifications is asked about each time', () async {
      List<ScreenElement> shade(String who) => [
        words(1, 'Tue, Dec 29'),
        words(2, who, y: 900),
        field(3, 'Reply', text: 'Yes', y: 1000, isFocused: true),
        button(4, 'Send', y: 1000, resource: 'remote_input_send'),
      ];
      ScreenView of(String who) =>
          page(shade(who), appId: 'com.android.systemui', app: 'System UI');
      kit.screen.view = of('Vera');
      await kit.call('open_app', {'app': 'Notifications', 'task': 'Answer'});
      final card = await ask('send', 'Send');
      expect(card.action, contains('On the page: “Vera”'));
      expect(card.grants, isEmpty);
      expect((await press('send', 'Send')).isError, isFalse);
      // What stands at the top is the same for the next one.
      kit.screen.view = of('Bob');
      final tapped = await kit.call('tap', {'find': 'Send'});
      expect(tapped.text, contains('Use the action send'));
      expect(kit.deeds.where((it) => it.startsWith('tap')), ['tap 4']);
    });

    test(
      'from a page where people are chosen is asked about each time',
      () async {
        ScreenView to(String who) => page(
          [
            words(1, 'Forward to…'),
            words(2, who, y: 2200),
            button(3, null, x: 950, y: 2200, resource: 'send'),
          ],
          appId: 'com.whatsapp',
          app: 'WhatsApp',
        );
        kit.phone.apps.installed.add(
          const PhoneApp(id: 'com.whatsapp', name: 'WhatsApp'),
        );
        kit.screen.view = to('Vera');
        await kit.call('open_app', {'app': 'WhatsApp', 'task': 'Forward'});
        final card = await ask('send', 'send');
        expect(card.action, contains('On the page: “Vera”'));
        expect((await press('send', 'send')).isError, isFalse);
        kit.screen.view = to('Bob');
        final tapped = await kit.call('tap', {'find': 'send'});
        expect(tapped.text, contains('Use the action send'));
      },
    );

    test('by Enter is the same', () async {
      await open(chat('Vera', 'Hi'));
      final entered = await kit.call('press', {'key': 'enter'});
      expect(entered.text, contains('Use the action send'));
      expect(kit.deeds, ['open com.chat']);
    });

    test('is no such thing in a field that searches', () async {
      await open([field(2, 'Search', text: 'x', isFocused: true), send]);
      expect((await kit.call('press', {'key': 'enter'})).isError, isFalse);
    });

    test('is asked each time where the page does not say to whom', () async {
      await open([field(2, 'Message', text: 'Hi'), send]);
      final card = await ask('send', 'Send');
      expect(card.action, contains('does not say to whom'));
      expect(card.grants, isEmpty);
      expect((await press('send', 'Send')).isError, isFalse);
      expect((await kit.call('tap', {'find': 'Send'})).isError, isTrue);
    });

    test('goes without another question to those named at the start', () async {
      await kit.open(chat('Vera', 'Hi'));
      expect((await kit.call('tap', {'find': 'Send'})).isError, isFalse);
      kit.screen.view = page(chat('Bob', 'Hi'));
      expect((await kit.call('tap', {'find': 'Send'})).isError, isTrue);
    });

    test('is known in other languages and by the id of the button', () async {
      for (final (label, id) in [
        ('Enviar', null),
        ('Отправить', null),
        ('送信', null),
        (null, 'send'),
        (null, 'chat_send_button'),
      ]) {
        final it = button(9, label, x: 950, y: 2200, resource: id);
        await open([name('Vera'), it]);
        final tapped = await kit.call('tap', {'find': label ?? id});
        expect(tapped.text, contains('action send'), reason: label ?? id);
      }
      await open([name('Vera'), button(9, 'Sender settings')]);
      expect((await kit.call('tap', {'find': 'Sender'})).isError, isFalse);
    });
  });

  group('writing where an agent of this phone answers', () {
    const whatsApp = PhoneApp(id: 'com.whatsapp', name: 'WhatsApp');

    setUp(() {
      kit = ScreenKit(agentChats: {'@molty_bot', 'Molty', '+34 600 000 000'});
      kit.phone.apps.installed.add(whatsApp);
    });

    ScreenElement subtitle(String text) => words(5, text, y: 160);

    for (final (what, app, elements) in [
      ('the name of an agent', 'com.chat', chat('Molty', 'Hi')),
      ('the name of a bot', 'com.chat', chat('molty_bot', 'Hi')),
      ('a number', 'com.chat', chat('+34 600-000-000', 'Hi')),
      ('the chat with oneself', 'com.whatsapp', chat('Vera (You)', 'Hi')),
      (
        'a page that says it is a bot',
        'com.chat',
        [subtitle('bot'), ...chat('Helper', 'Hi')],
      ),
    ]) {
      test('is asked about each time, known by $what', () async {
        kit.screen.view = page(elements, appId: app);
        await kit.call('open_app', {'app': app, 'task': 'Write'});
        final card = await ask('send', 'Send');
        expect(card.grants, isEmpty);
        expect(card.explanation, contains('each message'));
        expect((await press('send', 'Send')).isError, isFalse);
        expect((await kit.call('tap', {'find': 'Send'})).isError, isTrue);
      });
    }

    test('is not allowed with the app either', () async {
      kit.screen.view = page(chat('Molty', 'Hi'));
      final opening = {
        'action': 'open_app',
        'app': 'Chat',
        'people': ['Molty', 'Vera'],
        'task': 'Write',
      };
      final card = await kit.kit.card('screen', opening);
      expect(card.grants.keys, ['open_app com.chat', 'send com.chat Vera']);
      await kit.kit.call('screen', opening);
      expect((await kit.call('tap', {'find': 'Send'})).isError, isTrue);
      kit.screen.view = page(chat('Vera', 'Hi'));
      expect((await kit.call('tap', {'find': 'Send'})).isError, isFalse);
    });
  });

  group('paying', () {
    final shop = [
      words(1, 'Pizza Roma'),
      words(3, 'Total €12.50', y: 1500),
      button(9, 'Pay now', y: 2100),
    ];

    test('is asked about with what the page says, every time', () async {
      await open(shop);
      final tapped = await kit.call('tap', {'find': 'Pay now'});
      expect(tapped.text, contains('Use the action pay'));
      final card = await ask('pay', 'Pay now');
      expect(card.action, contains('Press a button about money in “Chat”'));
      expect(card.action, contains('“Pay now”'));
      expect(card.action, contains('“Total €12.50”'));
      expect(card.grants, isEmpty);
      expect((await press('pay', 'Pay now')).isError, isFalse);
      expect(kit.deeds, ['open com.chat', 'tap 9']);
      expect((await kit.call('tap', {'find': 'Pay now'})).isError, isTrue);
    });

    test('stops when the sum is another one', () async {
      await open(shop);
      await ask('pay', 'Pay now');
      kit.screen.view = page([
        shop.first,
        words(3, 'Total €99.00', y: 1500),
        shop.last,
      ]);
      expect((await press('pay', 'Pay now')).isError, isTrue);
      expect(kit.deeds, ['open com.chat']);
    });

    test('is always asked about by the runtime', () {
      final risks = kit.kit.tools.tools.single.actionRisks;
      expect(risks['pay'], ToolRisk.spend);
      expect(risks['send'], ToolRisk.outbound);
    });

    test('is no step of a row', () async {
      await open(shop);
      for (final action in ['pay', 'send']) {
        final row = await kit.row([
          {'action': action, 'find': 'Pay now'},
        ]);
        expect(row.isError, isTrue);
      }
      expect(kit.deeds, ['open com.chat']);
    });
  });

  test('comes back to its app after an answer given in ours', () async {
    await open([button(9, 'Next')]);
    await kit.kit.tools.userAsked(isWaiting: true);
    // The phone shows nobody what is in our own app.
    kit.phone.fail('screen.look', const PhoneFailed('Not for agents.'));
    kit.phone.apps.onOpen = (_) => kit.phone.heal('screen.look');
    await kit.kit.tools.userAsked(isWaiting: false);
    expect((await kit.call('tap', {'find': 'Next'})).isError, isFalse);
    expect(kit.deeds, ['open com.chat', 'open com.chat', 'tap 9']);
  });

  group('the notifications', () {
    test('open like an app, and only when allowed', () async {
      await open([button(9, 'Next')]);
      final pressed = await kit.call('press', {'key': 'notifications'});
      expect(pressed.text, contains('open_app with the app "Notifications"'));
      kit.screen.onAct = (_) => kit.screen.view = page(
        [button(4, 'Clear all')],
        appId: 'com.android.systemui',
        app: 'System UI',
      );
      final card = await kit.kit.card('screen', {
        'action': 'open_app',
        'app': 'Notifications',
        'task': 'Tidy up',
      });
      expect(card.grants.keys, ['open_app com.android.systemui']);
      final opened = await kit.call('open_app', {
        'app': 'Notifications',
        'task': 'Tidy up',
      });
      expect(opened.text, contains('Clear all'));
      expect(kit.deeds, ['open com.chat', 'press ScreenKey.notifications']);
      expect(kit.kit.tools.screenReach, ScreenReach.chats);
    });
  });

  group('what the model is told', () {
    HostTool offered() => kit.kit.tools.tools.single;

    test('is offered directly once it is on', () {
      expect(offered().descriptor.isEager, isTrue);
      expect(offered().note, contains('use-the-phone'));
      kit.phone.setPermission(PhoneAbility.screen, PermissionState.denied);
      expect(offered().descriptor.isEager, isFalse);
      expect(offered().note, contains('has not switched that on'));
      expect(offered().note, contains('Use other apps'));
    });
  });

  test('a routine waits before it does anything', () async {
    final slow = ToolKit([
      ScreenTool(notice: const Duration(days: 1)),
    ], phone: kit.phone);
    kit.screen.view = page([button(1, 'Next')]);
    const by = Principal(id: 'cron', surface: Surface.scheduled);
    final opening = slow.call('screen', {
      'action': 'open_app',
      'app': 'Chat',
      'task': 'Read',
    }, by: by);
    await pumpEventQueue();
    expect(kit.deeds, isEmpty);
    kit.screen.stopByUser();
    final result = await opening;
    expect(result.isError, isTrue);
    expect(kit.deeds, isEmpty);
  });
}
