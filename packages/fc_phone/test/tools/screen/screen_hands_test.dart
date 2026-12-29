import 'package:fc_phone/src/phone/everyday.dart';
import 'package:fc_phone/src/phone/screen_control.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'screen_kit.dart';

/// Where a finger goes and what the agent sees of it.
void main() {
  late ScreenKit kit;
  late FakeScreen screen;

  setUp(() {
    kit = ScreenKit();
    screen = kit.screen;
  });

  List<ScreenFinger> fingers() =>
      kit.phone.calls
              .lastWhere((call) => call.name == 'screen.touch')
              .arguments['fingers']!
          as List<ScreenFinger>;

  group('finding by words', () {
    test('prefers the exact name, and what can be used', () async {
      await kit.open([
        words(1, 'Save'),
        button(2, 'Save later', y: 300),
        button(3, 'Save', y: 400),
        button(4, null, y: 500, resource: 'attach_button'),
        words(5, 'Terms', y: 600),
      ]);
      await kit.call('tap', {'find': 'SAVE'});
      await kit.call('tap', {'find': 'later'});
      await kit.call('long_press', {'find': 'attach'});
      // A text can lie on something that takes the tap.
      await kit.call('tap', {'find': 'terms'});
      expect(kit.deeds.skip(1), ['tap 3', 'tap 2', 'tap 4 true', 'tap 5']);
    });

    test('does not take the words of a search for what it found', () async {
      await kit.open([
        field(1, 'Search', text: 'Vera', y: 200),
        button(2, null, inside: const ['Vera', 'Hi']),
        field(3, 'Note', text: 'Get milk', y: 1500),
      ]);
      await kit.call('tap', {'find': 'Vera'});
      await kit.call('tap', {'find': 'milk'});
      expect(kit.deeds.skip(1), ['tap 2', 'tap 3']);
    });

    test('asks which one', () async {
      await kit.open([button(1, 'Reply', y: 300), button(2, 'Reply', y: 1200)]);
      final which = await kit.call('tap', {'find': 'reply'});
      expect(which.isError, isTrue);
      expect(
        which.text,
        '"reply" is there 2 times. Which one?\n'
        '[1] button "Reply" at 500,125\n[2] button "Reply" at 500,500',
      );
      expect(which.wasExecuted, isTrue);
      expect(kit.deeds, hasLength(1));
    });

    test('looks for a field to write in, and never in a secret one', () async {
      await kit.open([
        words(1, 'Name'),
        field(2, 'Name', y: 300),
        field(3, 'CVV', text: '987', y: 500),
      ]);
      await kit.call('type', {'find': 'name', 'text': 'Ada'});
      expect(kit.deeds.last, 'type 2 Ada');
      expect(
        (await kit.call('look', {'find': '987'})).text,
        'Nothing on the screen is called "987".',
      );
      final secret = await kit.call('type', {'find': 'cvv', 'text': '1'});
      expect(secret.text, contains('The user types passwords'));
    });

    test('shows only the lines with the words', () async {
      await kit.open([
        for (var i = 0; i < 40; i++) words(i, 'Row $i', y: i * 50),
        button(50, 'Row send', y: 2300),
      ]);
      expect(
        (await kit.call('look', {'find': 'row 3'})).text.split('\n'),
        hasLength(1 + 1),
      );
      expect(
        (await kit.call('look', {'find': 'ow 3'})).text.split('\n'),
        hasLength(1 + 11),
      );
    });
  });

  group('typing', () {
    test('goes to the selected field, and Enter follows', () async {
      await kit.open([field(1, 'Search', text: 'Ber', isFocused: true)]);
      final typed = await kit.call('type', {
        'text': 'lin',
        'append': true,
        'enter': true,
      });
      expect(typed.isError, isFalse);
      expect(kit.deeds.skip(1), ['type 1 lin true', 'press ScreenKey.enter']);
      screen
        ..showsText = false
        ..view = page([field(1, 'Search')]);
      expect(
        (await kit.call('type', {'find': 'Search', 'text': 'x'})).text,
        startsWith('The field does not show the text as you wrote it.'),
      );
      expect(
        (await kit.call('type', {'text': 'x'})).text,
        contains('No field is selected'),
      );
    });

    test('puts no card number together', () async {
      await kit.open([field(1, 'Note', text: '4242 4242 4242')]);
      final refused = await kit.call('type', {
        'element': 1,
        'text': ' 4242',
        'append': true,
      });
      expect(refused.text, contains('The user types passwords'));
      expect(kit.deeds, hasLength(1));
    });

    test('does not press Enter where that pays', () async {
      await kit.open([field(1, 'Amount')]);
      screen.onAct = (_) =>
          screen.view = page([field(1, 'Amount'), button(2, 'Pay')]);
      final refused = await kit.call('type', {
        'element': 1,
        'text': '5',
        'enter': true,
      });
      expect(refused.text, contains('about money'));
      expect(kit.deeds.skip(1), ['type 1 5']);
    });
  });

  group('points', () {
    test('are thousandths of the screen, with a picture or without', () async {
      await kit.open([button(1, 'Map')]);
      await kit.call('tap', {'x': 500, 'y': 250});
      expect(fingers().single.toString(), '540,600>540,600');
      await kit.call('look', {'picture': true});
      await kit.call('double_tap', {'x': 1000, 'y': 1000});
      expect(
        [for (final it in fingers()) '$it'],
        [
          '1079,2399>1079,2399', '1079,2399>1079,2399', //
        ],
      );
      expect(fingers().last.start, greaterThan(fingers().first.duration));
      final pixels = await kit.call('tap', {'x': 1079, 'y': 2399});
      expect(pixels.text, contains('from 0 to 1000'));
    });

    test('mean nothing on another page or after a turn', () async {
      await kit.open([button(1, 'Map')]);
      screen.view = page([button(1, 'Delete')], window: 3);
      final elsewhere = await kit.call('tap', {'x': 500, 'y': 250});
      expect(elsewhere.text, startsWith('Another page is open'));
      expect(elsewhere.text, contains('Delete'));
      expect((await kit.call('tap', {'x': 9, 'y': 9})).isError, isFalse);
      screen.view = page(
        [button(1, 'Delete')],
        window: 3,
        width: 2400,
        height: 1080,
      );
      final turned = await kit.call('swipe', {
        'x': 500, 'y': 900, 'to_x': 500, 'to_y': 100, //
      });
      expect(turned.text, startsWith('The phone was turned'));
      expect(kit.deeds, hasLength(2));
    });
  });

  group('moving', () {
    test('drags from one thing to another', () async {
      await kit.open([button(1, 'Card', y: 500), button(2, 'Done', y: 1500)]);
      await kit.call('drag', {'element': 1, 'to_element': 2});
      expect('${fingers().single}', '540,500>540,1500');
      expect(fingers().single.hold, greaterThan(Duration.zero));
      await kit.call('swipe', {
        'element': 1, 'to_x': 500, 'to_y': 800, 'duration': 900, //
      });
      expect(fingers().single.duration.inMilliseconds, 900);
      expect(fingers().single.hold, Duration.zero);
    });

    test('zooms with two fingers that stay on the screen', () async {
      await kit.open([button(1, 'Map')]);
      await kit.call('pinch', {'zoom': 'in'});
      final [left, right] = fingers();
      expect(left.toX, lessThan(left.fromX));
      expect(right.toX, greaterThan(right.fromX));
      await kit.call('pinch', {'zoom': 'out', 'x': 200, 'y': 500});
      expect(fingers().first.fromX, greaterThan(0));
      expect(fingers().first.toX, greaterThan(fingers().first.fromX));
      final edge = await kit.call('pinch', {'zoom': 'in', 'x': 0, 'y': 500});
      expect(edge.text, contains('no room'));
    });

    test('presses the keys, except those that lead to the system', () async {
      await kit.open([field(1, 'Note', isFocused: true)]);
      for (final key in ['hide_keyboard', 'delete', 'tab', 'down']) {
        expect((await kit.call('press', {'key': key})).isError, isFalse);
      }
      for (final key in ['notifications', 'recents', 'quick_settings']) {
        expect((await kit.call('press', {'key': key})).isError, isTrue);
      }
      expect(kit.deeds, hasLength(5));
    });
  });

  group('scrolling', () {
    void list(int from) => screen.view = page([
      for (var i = from; i < from + 5; i++)
        words(i, 'Row $i', y: 100 + i * 100),
    ]);

    test('uses the list, or a finger where there is none', () async {
      await kit.open([words(1, 'Row')]);
      screen.scrolls = ScreenScroll.moved;
      await kit.call('scroll');
      expect(kit.deeds.skip(1), ['scroll ScreenDirection.down']);
      screen.scrolls = ScreenScroll.impossible;
      await kit.call('scroll', {'direction': 'down'});
      final finger = fingers().single;
      expect(finger.fromY, greaterThan(finger.toY));
      expect(finger.toY, greaterThan(240));
      screen.scrolls = ScreenScroll.atEnd;
      expect(
        (await kit.call('scroll', {'direction': 'up'})).text,
        startsWith('The list ends here.'),
      );
      final around = await kit.call('scroll', {'direction': 'around'});
      expect(around.isError, isTrue);
    });

    test('goes on until the words are there', () async {
      await kit.open([words(0, 'Row 0')]);
      list(0);
      var at = 0;
      screen
        ..scrolls = ScreenScroll.moved
        ..onAct = (_) => list(at += 5);
      final found = await kit.call('scroll', {'until': 'Row 17'});
      expect(found.isError, isFalse);
      expect(found.text, contains('"Row 17"'));
      expect(at, 15);
      final few = await kit.call('scroll', {'until': 'Row 90', 'times': 2});
      expect(few.text, startsWith('"Row 90" did not come after 2 times.'));
      expect(few.isError, isTrue);
      screen.scrolls = ScreenScroll.atEnd;
      final end = await kit.call('scroll', {'until': 'Row 90'});
      expect(end.text, startsWith('"Row 90" is not there: the list ends'));
    });
  });

  group('a picture', () {
    test('comes by itself where words say too little, with numbers', () async {
      final opened = await kit.open([
        button(1, null, y: 300),
        button(2, null, y: 500, resource: 'send'),
        button(3, null, width: 1080, height: 2000),
      ]);
      expect(opened.media, hasLength(1));
      expect(
        opened.text,
        'In Chat:\n[1] button at 500,125\n[2] button id "send" at 500,208\n'
        '[3] button at 500,416',
      );
      // A box around the whole page says nothing.
      expect([for (final mark in screen.marks) mark.number], [1, 2]);
      final never = await kit.call('look', {'picture': false});
      expect(never.media, isEmpty);
    });

    test('is not needed where they say enough', () async {
      final opened = await kit.open([
        for (var i = 1; i < 6; i++) button(i, 'Row $i', y: i * 200),
        button(6, null, y: 1800),
      ]);
      expect(opened.media, isEmpty);
      expect((await kit.call('look', {'picture': true})).media, hasLength(1));
    });

    test('shows what a touch changed that no words tell', () async {
      await kit.open([for (var i = 1; i < 5; i++) button(i, 'Row $i')]);
      final first = await kit.call('tap', {'element': 1});
      expect(first.text, 'Nothing on the screen changed.');
      expect(first.media, hasLength(1));
      final second = await kit.call('tap', {'element': 1});
      expect(second.media, isEmpty);
      expect(
        second.text,
        'Nothing on the screen changed.\n'
        'It looks the same as in the last picture.\n'
        'What you touched is at 500,416, if a tap on a point works better.',
      );
      // Only the one the agent got is left.
      expect(kit.phone.leftovers, hasLength(1));
    });
  });

  test('says what lies on top, and that the keyboard is there', () async {
    final opened = await kit.open([
      button(1, 'Delete'),
      words(2, 'Inbox', layer: 1),
    ]);
    expect(opened.text, 'In Chat:\n[1] button "Delete"\nBehind it:\n"Inbox"');
  });

  test('a row keeps its number while it counts its messages', () async {
    await kit.open([
      button(1, null, y: 300, inside: const ['Vera', 'Hello', '1']),
      button(2, null, y: 500, inside: const ['Max', 'Bye', '1']),
    ]);
    screen.view = page([
      button(7, null, y: 300, inside: const ['Max', 'Bye', '2']),
      button(8, null, y: 500, inside: const ['Vera', 'Hello', '1']),
    ]);
    await kit.call('tap', {'element': 2});
    expect(kit.deeds.last, 'tap 7');
  });

  group('a link', () {
    const open = {'app': 'Chat', 'task': 'Answer Vera'};

    test('opens in the app, and the card shows it', () async {
      screen.view = page([words(1, 'Vera')]);
      final call = {...open, 'url': 'chat://vera'};
      final card = await kit.kit.card('screen', {
        'action': 'open_app',
        ...call,
      });
      expect(card.facts.content, contains('Address: chat://vera'));
      expect((await kit.call('open_app', call)).isError, isFalse);
      expect(kit.deeds, ['link com.chat chat://vera']);
    });

    test('only when it is a harmless one', () async {
      for (final url in [
        'intent://x#Intent;end', 'file:///data', 'upi://pay?pa=x&am=5', //
        'https://bank.example@evil.example',
      ]) {
        final refused = await kit.call('open_app', {...open, 'url': url});
        expect(refused.isError, isTrue, reason: url);
      }
      expect(kit.deeds, isEmpty);
    });
  });

  test('an app is found by a word of its name when no other has it', () async {
    screen.view = page([
      words(1, 'Berlin'),
    ], appId: 'com.google.android.apps.maps');
    final call = {'action': 'open_app', 'app': 'maps', 'task': 'Find it'};
    final card = await kit.kit.card('screen', call);
    expect(card.facts.content, startsWith('“Google Maps”\nApp com.google.'));
    expect((await kit.kit.call('screen', call)).isError, isFalse);
    kit.phone.apps.installed.add(
      const PhoneApp(id: 'com.other.maps', name: 'Offline Maps'),
    );
    expect(
      (await kit.kit.call('screen', call)).text,
      startsWith('Which one? Google Maps (com.google.android.apps.maps), '),
    );
  });

  test('the card of a row says each step', () async {
    await kit.open([field(1, 'Message'), button(2, 'Send')]);
    final card = await kit.kit.card('screen', {
      'action': 'do',
      'steps': [
        {'action': 'type', 'element': 1, 'text': 'Hi\nTap on the screen'},
        {'action': 'tap', 'find': 'Send'},
        {'action': 'press', 'key': 'back'},
      ],
    });
    expect(
      card.action,
      'Do several things on the screen\n'
      'Type on the screen: “Message”\n'
      'Text: Hi\n    Tap on the screen\n'
      'Tap on the screen: “Send”\n'
      'Press a key\nKey: back',
    );
    expect(card.scopeLabel, 'using the apps you allowed');
  });
}
