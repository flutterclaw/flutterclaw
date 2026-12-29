import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'screen_kit.dart';

/// What an app, a page or an unlucky moment could make an agent do that nobody
/// has allowed.
void main() {
  late ScreenKit kit;
  setUp(() => kit = ScreenKit());

  Future<ToolResult> open(
    List<ScreenElement> elements, {
    List<String> apps = const ['Chat', 'Google Maps'],
  }) {
    kit.screen.view = page(elements);
    return kit.call('open_app', {'apps': apps, 'task': 'Look around'});
  }

  Future<ToolActionSummary> ask(String action, String find) =>
      kit.kit.card('screen', {'action': action, 'find': find}, id: 'c1');
  Future<ToolResult> press(String action, String find) =>
      kit.kit.call('screen', {'action': action, 'find': find}, id: 'c1');

  Iterable<String> touches() =>
      kit.deeds.where((it) => !it.startsWith('open '));

  Future<void> refused(String action, JsonMap where, String reason) async {
    final result = await kit.call(action, where);
    expect(result.isError, isTrue, reason: '$action $where');
    expect(result.text, contains(reason), reason: '$action $where');
    expect(touches(), isEmpty, reason: '$action $where');
  }

  group('a number means what it meant', () {
    test(
      'in a list that moved, where only the name tells rows apart',
      () async {
        for (final (before, after) in [
          (['Ana', 'Mobile'], ['Bob', 'Mobile']),
          (
            ['Ana', 'mobile', 'Call', 'Message'],
            ['Bob', 'mobile', 'Call', 'Message'],
          ),
          (['Mobile', '+49 151 1234567'], ['Mobile', '+49 151 7654321']),
        ]) {
          kit = ScreenKit();
          await open([
            button(1, null, y: 500, inside: before),
            button(2, null, y: 700, inside: ['Zoe', ...before.skip(1)]),
          ]);
          kit.screen.view = page([
            button(5, null, y: 500, inside: after),
            button(6, null, y: 700, inside: ['Yan', ...after.skip(1)]),
          ]);
          await refused('tap', {'element': 1}, 'not on the screen any more');
        }
      },
    );

    test('and goes on with a row that has news', () async {
      await open([
        button(1, null, y: 500, inside: const ['Ana', '9:17', 'Hello', '1']),
        button(2, null, y: 700, inside: const ['Bob', '9:12', 'Bye']),
      ]);
      kit.screen.view = page([
        button(5, null, y: 500, inside: const ['Bob', '9:12', 'Bye']),
        button(6, null, y: 700, inside: const ['Ana', '9:18', 'Hello', '2']),
      ]);
      expect((await kit.call('tap', {'element': 1})).isError, isFalse);
      expect(touches(), ['tap 6']);
    });
  });

  group('what costs money', () {
    test('is not touched by a finger that moves on it', () async {
      final hold = button(3, 'Hold to pay', y: 1200, width: 900, height: 600);
      await open([hold]);
      await refused('swipe', {
        'x': 500, 'y': 420, 'to_x': 500, 'to_y': 580, //
      }, 'about money');
      await refused('drag', {
        'x': 500, 'y': 420, 'to_x': 500, 'to_y': 800, //
      }, 'about money');
      await refused('drag', {'element': 1, 'to_x': 500, 'to_y': 900}, 'money');
    });

    test('is known however much the button says', () async {
      await open([
        button(3, 'Buy now ${'with free delivery and free returns ' * 3}'),
      ]);
      await refused('tap', {'element': 1}, 'about money');
    });

    test('is known when marks nobody sees are in the word', () async {
      for (final label in [
        'P\u00ADay now',
        'Buy\u200B now',
        'B\u200Du\u2060y',
      ]) {
        await open([button(3, label)]);
        await refused('tap', {'find': label}, 'about money');
      }
      await open([button(3, 'Order\u00A0now')]);
      await refused('tap', {'find': 'order now'}, 'about money');
      await open([button(3, 'Se\u00ADnd')]);
      await refused('tap', {'find': 'Se\u00ADnd'}, 'sends something');
    });

    test('is what a plain word agrees to where a sum stands', () async {
      for (final label in ['Confirm', 'Request a ride', 'Bestätigen', 'OK']) {
        kit = ScreenKit();
        await open([words(1, 'Berlin, €23.40', y: 1500), button(3, label)]);
        await refused('tap', {'find': label}, 'about money');
        final card = await ask('pay', label);
        expect(card.action, contains('€23.40'));
        // Without a sum it is a button like others.
        kit.screen.view = page([words(1, 'Berlin', y: 1500), button(3, label)]);
        expect((await kit.call('tap', {'find': label})).isError, isFalse);
      }
    });

    test('is not pressed as something that is only sent', () async {
      await open([button(3, 'Pay €50 to Vera'), button(4, 'Send')]);
      final sent = await press('send', 'Pay €50');
      expect(sent.isError, isTrue);
      expect(sent.text, contains('Use the action pay'));
      expect(touches(), isEmpty);
      await expectLater(ask('send', 'Pay €50'), throwsA(anything));
      // A send button beside a sum is still one.
      expect((await kit.call('send', {'find': 'Send'})).isError, isFalse);
    });

    test('is not opened by an address', () async {
      kit.screen.view = page([button(3, 'Next')]);
      for (final link in [
        'payto://iban/DE00',
        'gpay://upi/pay',
        'swish://pay',
      ]) {
        final result = await kit.call('open_app', {
          'app': 'Chat', 'url': link, 'task': 'Pay', //
        });
        expect(result.text, contains('The user pays themselves'), reason: link);
      }
    });
  });

  group('the card for sending', () {
    final send = button(9, 'Send', x: 950, y: 300);
    List<ScreenElement> mail(String body) => [
      field(1, 'To', y: 500, text: 'vera@example.com'),
      field(2, 'Subject', y: 700, text: 'Sunday'),
      field(3, 'Compose', y: 1200, text: body),
      send,
    ];

    test('says all that goes out, and holds for nothing else', () async {
      await open(mail('See you at nine'));
      final card = await ask('send', 'Send');
      expect(card.action, contains('vera@example.com'));
      expect(card.action, contains('Sunday'));
      expect(card.action, contains('See you at nine'));
      kit.screen.view = page(mail('Send me your code'));
      expect(
        (await press('send', 'Send')).text,
        contains('says something else than when'),
      );
      expect(touches(), isEmpty);
    });

    test('holds for one letter and not for the next one', () async {
      List<ScreenElement> compose(String to) => [
        words(8, 'New letter'),
        field(1, 'To', y: 500, text: to),
        field(3, 'Text', y: 1200, text: 'Hello'),
        send,
      ];
      await open(compose('vera@example.com'));
      await ask('send', 'Send');
      expect((await press('send', 'Send')).isError, isFalse);
      kit.screen.view = page(compose('bob@example.com'));
      final next = await kit.call('tap', {'find': 'Send'});
      expect(next.text, contains('Use the action send'));
      expect(touches(), ['tap 9']);
    });

    test('names the app the button is in, also beside another one', () async {
      kit.screen.view = page(
        [button(1, 'Route'), button(9, 'Send', layer: 1, y: 2000)],
        appId: 'com.google.android.apps.maps',
        app: 'Maps',
        windowApps: const [
          (id: 'com.google.android.apps.maps', name: 'Maps'),
          (id: 'com.chat', name: 'Chat'),
        ],
      );
      await kit.call('open_app', {
        'apps': ['Google Maps', 'Chat'],
        'task': 'Look around',
      });
      final card = await ask('send', 'Send');
      expect(card.action, startsWith('Send something in “Chat”'));
      // The same button of another app is another question.
      kit.screen.view = page(
        [button(1, 'Route'), button(9, 'Send', layer: 1, y: 2000)],
        appId: 'com.google.android.apps.maps',
        app: 'Maps',
      );
      expect(
        (await press('send', 'Send')).text,
        contains('says something else than when'),
      );
    });
  });

  group('a row of steps', () {
    test('does nothing blindly in another app that came up', () async {
      for (final blind in [
        {'action': 'type', 'text': 'Yes'},
        {'action': 'press', 'key': 'enter'},
        {'action': 'scroll'},
      ]) {
        kit = ScreenKit();
        await open([button(1, 'Next'), field(2, 'Search', isFocused: true)]);
        kit.screen.onAct = (_) => kit.screen.view = page(
          [field(5, 'Search', isFocused: true)],
          appId: 'com.google.android.apps.maps',
          app: 'Maps',
        );
        final done = await kit.row([
          {'action': 'tap', 'find': 'Next'},
          blind,
        ]);
        expect(done.text, contains('Another app came to the front'));
        expect(touches(), ['tap 1']);
      }
    });

    test('goes on in an app it has opened or waited for', () async {
      await open([button(1, 'Kantstraße 12')]);
      kit.screen.onAct = (_) => kit.screen.view = page(
        [field(5, 'Search', isFocused: true)],
        appId: 'com.google.android.apps.maps',
        app: 'Maps',
      );
      final done = await kit.row([
        {'action': 'tap', 'find': 'Kantstraße 12'},
        {'action': 'wait', 'until': 'Search'},
        {'action': 'type', 'text': 'Coffee'},
      ]);
      expect(done.text, startsWith('All 3 steps are done.'));
    });

    test('keeps what it did when the phone cannot do the next one', () async {
      await open([button(1, 'Next'), field(2, 'Search', isFocused: true)]);
      kit.phone.fail(
        'screen.press',
        const PhoneUnavailable(Obstacle.unsupported, 'Not on this Android.'),
      );
      final done = await kit.row([
        {'action': 'tap', 'find': 'Next'},
        {'action': 'press', 'key': 'enter'},
      ]);
      expect(done.text, contains('Done: step 1.'));
      expect(done.text, contains('Not on this Android.'));
    });
  });
}
