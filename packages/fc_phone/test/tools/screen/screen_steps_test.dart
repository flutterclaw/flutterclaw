import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/src/phone/phone_error.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'screen_kit.dart';

/// Several steps in one call, waiting, and what ends both.
void main() {
  late ScreenKit kit;
  late FakeScreen screen;

  setUp(() {
    kit = ScreenKit();
    screen = kit.screen;
  });

  final search = button(1, 'Search', y: 200);
  final send = button(3, 'Next', x: 950, y: 2200);

  /// A search that finds Vera, and a chat with her.
  void react(PhoneCall call) {
    switch (call.name) {
      case 'screen.tapElement' when call.arguments['element'] == 1:
        screen.view = page([field(2, 'Search', y: 200, isFocused: true)]);
      case 'screen.type' when call.arguments['element'] == 2:
        screen.view = page([
          field(2, 'Search', text: 'Vera', y: 200, isFocused: true),
          button(5, null, y: 400, inside: const ['Vera', '9:14']),
        ]);
      case 'screen.tapElement' when call.arguments['element'] == 5:
        screen.view = page([words(6, 'Vera'), field(7, 'Message'), send]);
      case 'screen.type' when call.arguments['element'] == 7:
        screen.view = page([
          words(6, 'Vera'),
          field(7, 'Message', text: 'Hi'),
          send,
        ]);
      default:
    }
  }

  group('a row of steps', () {
    test('is done in one call, by names the agent does not see yet', () async {
      await kit.open([search]);
      screen.onAct = react;
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'type', 'text': 'Vera'},
        {'action': 'wait', 'until': '9:14'},
        {'action': 'tap', 'find': '9:14'},
        {'action': 'type', 'find': 'message', 'text': 'Hi'},
      ]);
      expect(done.isError, isFalse);
      expect(done.text, startsWith('All 5 steps are done.\nIn Chat:\n'));
      expect(done.text, contains('text field "Message": "Hi"'));
      expect(kit.deeds.skip(1), [
        'tap 1', 'type 2 Vera', 'tap 5', 'type 7 Hi', //
      ]);
      // Whoever watches reads each of them, but not what is written.
      expect(screen.steps.skip(1), [
        'Tap on the screen: “Search”',
        'Type on the screen: “Search”',
        'Wait for the screen',
        'Tap on the screen: “Vera · 9:14”',
        'Type on the screen: “Message”',
      ]);
    });

    test('ends at the first one that does not work', () async {
      await kit.open([search]);
      screen.onAct = react;
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'type', 'text': 'Vera'},
        {'action': 'tap', 'find': 'Max'},
        {'action': 'press', 'key': 'back'},
        {'action': 'press', 'key': 'home'},
      ]);
      expect(done.isError, isFalse);
      expect(
        done.text,
        startsWith(
          'Done: steps 1 to 2.\n'
          'Step 3 (tap) was not done: Nothing on the screen is called "Max".\n'
          'Not done: steps 4 to 5.\nIn Chat:\n',
        ),
      );
      expect(done.text, contains('Vera · 9:14'));
      expect(kit.deeds.last, 'type 2 Vera');

      final nothing = await kit.row([
        {'action': 'tap', 'find': 'Max'},
        {'action': 'press', 'key': 'back'},
      ]);
      expect(nothing.isError, isTrue);
      expect(nothing.text, contains('Not done: step 2.'));
    });

    test('is checked before anything is done', () async {
      await kit.open([search]);
      for (final (steps, why) in [
        (<JsonMap>[], '"steps" is missing'),
        (List.filled(13, {'action': 'tap', 'find': 'Search'}), 'more than 12'),
        (
          [
            {'action': 'tap', 'find': 'Search'},
            {'action': 'apps'},
          ],
          'Step 2:',
        ),
        (
          [
            {'action': 'tap', 'find': 'Search'},
            {'action': 'do'},
          ],
          'Step 2:',
        ),
      ]) {
        final refused = await kit.row(steps);
        expect(refused.isError, isTrue);
        expect(refused.text, contains(why));
      }
      expect(kit.deeds, hasLength(1));
    });

    test('stops where it would be about money', () async {
      await kit.open([search]);
      screen.onAct = (_) => screen.view = page([button(4, 'Pay now')]);
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'tap', 'find': 'Pay now'},
      ]);
      expect(
        done.text,
        contains('Step 2 (tap) was not done: This is about money'),
      );
      expect(kit.deeds, hasLength(2));
    });

    test('stops when another app comes to the front', () async {
      await kit.open([search]);
      screen.onAct = (_) => screen.view = page(
        [button(4, 'Allow')],
        appId: 'com.google.android.permissioncontroller',
        app: 'Permissions',
      );
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'tap', 'find': 'Allow'},
      ]);
      expect(done.text, contains('Step 2 (tap) was not done: Now Permissions'));
      expect(done.text, isNot(contains('Allow"')));
      expect(kit.deeds, hasLength(2));
    });

    test('tells what is done when the system hides what is there', () async {
      await kit.open([search]);
      screen.onAct = (_) =>
          kit.phone.fail('screen.look', const PhoneFailed('Not for agents.'));
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'tap', 'find': 'Allow'},
      ]);
      expect(
        done.text,
        'Done: step 1.\nStep 2 (tap) was not done: Not for agents.\n'
        'Not for agents.',
      );
      // There is a way out of it.
      expect((await kit.call('press', {'key': 'back'})).isError, isFalse);
      expect(kit.deeds.last, 'press ScreenKey.back');
    });

    test('does nothing blindly in a dialog nobody knew of', () async {
      await kit.open([search, field(2, 'Name', isFocused: true)]);
      screen.onAct = (_) => screen.view = page(
        [words(8, 'Delete all?'), button(9, 'Delete')],
        window: 4,
        isDialog: true,
      );
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'press', 'key': 'enter'},
      ]);
      expect(done.text, contains('Something opened on top of the page'));
      expect(done.text, contains('Delete all?'));
      expect(kit.deeds, hasLength(2));
      // Whoever names what is there knows it.
      final named = await kit.row([
        {'action': 'tap', 'find': 'Delete all?'},
        {'action': 'press', 'key': 'back'},
      ]);
      expect(named.text, startsWith('All 2 steps are done.'));
    });

    test('stops when the user takes the phone', () async {
      await kit.open([search, send]);
      screen.onAct = (_) {
        screen
          ..onAct = null
          ..pauseByUser()
          ..resume();
      };
      final done = await kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'tap', 'find': 'Next'},
      ]);
      expect(
        done.text,
        contains('Step 2 (tap) was not done: The user has used'),
      );
      expect(kit.deeds, hasLength(2));
    });

    test('says what is done when the user stops it', () async {
      await kit.open([search, send]);
      final held = kit.phone.hold('screen.show');
      final call = kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'tap', 'find': 'Next'},
      ]);
      await pumpEventQueue();
      screen.onAct = (_) => screen.stopByUser();
      held.complete();
      final done = await call;
      expect(done.isError, isTrue);
      expect(done.text, startsWith('The user stopped it.'));
      expect(done.text, contains('Done: step 1.'));
      expect(done.text, contains('Step 2 (tap) was not done:'));
      expect(kit.deeds, hasLength(2));
    });

    test('lets go when the user is asked something', () async {
      await kit.open([search, send]);
      final call = kit.row([
        {'action': 'tap', 'find': 'Search'},
        {'action': 'wait', 'until': 'Nobody', 'seconds': 30},
        {'action': 'tap', 'find': 'Next'},
      ]);
      await pumpEventQueue();
      await kit.kit.tools.userAsked(isWaiting: true);
      final done = await call;
      expect(done.text, startsWith('The user is being asked something'));
      expect(done.text, contains('Done: step 1.'));
      expect(done.text, contains('Not done: steps 2 to 3.'));
      // The next one waits for the answer.
      final next = kit.call('tap', {'find': 'Next'});
      await pumpEventQueue();
      expect(kit.deeds, hasLength(2));
      await kit.kit.tools.userAsked(isWaiting: false);
      expect((await next).isError, isFalse);
      expect(kit.deeds, hasLength(3));
    });

    test('goes from one allowed app to another, and to no other', () async {
      screen.view = page([search]);
      await kit.call('open_app', {
        'apps': ['Chat', 'Google Maps'],
        'task': 'Where Vera is',
      });
      kit.phone.apps.onOpen = (id) =>
          screen.view = page([button(1, 'Route')], appId: id, app: 'Maps');
      final done = await kit.row([
        {'action': 'open_app', 'app': 'Google Maps'},
        {'action': 'tap', 'find': 'Route'},
        {'action': 'open_app', 'app': 'Settings'},
      ]);
      expect(done.text, contains('Done: steps 1 to 2.'));
      expect(done.text, contains('has not allowed Settings yet'));
      expect(done.text, contains('In Maps:'));
    });
  });

  group('waiting', () {
    test('ends with the first change, but not of a clock', () async {
      await kit.open([words(1, '0:41 / 3:15')]);
      var waits = 0;
      screen.onWait = () => screen.view = switch (++waits) {
        < 3 => page([words(1, '0:4$waits / 3:15')]),
        _ => page([words(1, 'The end')]),
      };
      final done = await kit.call('wait', {'seconds': 60});
      expect(done.text, 'In Chat:\n"The end"');
      expect(waits, 3);
    });

    test('says when nothing came', () async {
      await kit.open([search]);
      screen.onWait = () {};
      expect(
        (await kit.call('wait', {'seconds': 2})).text,
        'Nothing on the screen changed within 2 seconds.',
      );
      final until = await kit.call('wait', {'until': 'Sent', 'seconds': 2});
      expect(until.text, '"Sent" did not come within 2 seconds.');
      expect(until.isError, isTrue);
      final gone = await kit.call('wait', {'gone': 'search', 'seconds': 2});
      expect(gone.text, '"search" was still there after 2 seconds.');
    });

    test('for words that come or go', () async {
      await kit.open([words(1, 'Loading')]);
      screen.onWait = () => screen.view = page([words(1, 'Sent')]);
      expect((await kit.call('wait', {'until': 'sent'})).isError, isFalse);
      screen.onWait = () => screen.view = page([search]);
      expect(
        (await kit.call('wait', {'gone': 'sent'})).text,
        contains('"Search"'),
      );
    });

    test('for the first words of an app that opens', () async {
      var waits = 0;
      screen.onWait = () {
        screen.view = page([if (++waits == 2) search]);
      };
      final opened = await kit.open(const []);
      expect(opened.text, 'In Chat:\n[1] button "Search"');
      expect(waits, 2);
      void count() => waits++;
      screen
        ..onWait = count
        ..view = page(const []);
      final empty = await kit.call('open_app', {'app': 'Chat', 'task': 'Read'});
      expect(empty.isError, isFalse);
      expect(waits, 3);
    });
  });

  test('a failure tells what the agent does not know yet', () async {
    await kit.open([search]);
    kit.phone.fail('screen.tapElement', const PhoneFailed('Gone.'), times: 1);
    final same = await kit.call('tap', {'element': 1});
    expect((same.text, same.isError), ('Gone.', true));
    screen.view = page([send]);
    final changed = await kit.call('tap', {'element': 1});
    expect(changed.isError, isTrue);
    expect(changed.text, startsWith('[1] is not on the screen any more.\nIn'));
    expect(changed.text, contains('[2] button "Next"'));
    // Its words are those of others.
    expect(changed.wasExecuted, isTrue);
  });
}
