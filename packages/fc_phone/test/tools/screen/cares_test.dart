import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/src/tools/everyday/open_tool.dart';
import 'package:fc_phone/src/tools/screen/screen_change.dart';
import 'package:fc_phone/src/tools/screen/screen_deal.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../web/tool_kit.dart';
import 'screen_kit.dart';

/// Apps about money, passwords, rights and installing: the user allows them by
/// name, and inside of them what cannot be undone is asked about each time.
void main() {
  late ScreenKit kit;

  setUp(() {
    kit = ScreenKit();
    kit.phone.apps.installed.addAll(const [
      PhoneApp(id: 'com.my.bank', name: 'My Bank', care: AppCare.money),
      PhoneApp(id: 'com.store', name: 'Store', care: AppCare.installs),
      PhoneApp(id: 'com.termux', name: 'Termux', care: AppCare.commands),
    ]);
  });

  const rights = 'com.android.settings#rights';
  JsonMap opening(String app) => {
    'action': 'open_app',
    'app': app,
    'task': 'Look',
  };

  /// As the runtime does it: the card first, then the call.
  Future<ToolActionSummary> openAsked(String app, ScreenView view) async {
    kit.screen.view = view;
    final card = await kit.kit.card('screen', opening(app), id: 'o');
    await kit.kit.ok('screen', opening(app), id: 'o');
    return card;
  }

  Future<ToolActionSummary> ask(String action, JsonMap more) =>
      kit.kit.card('screen', {'action': action, ...more}, id: 'c');
  Future<ToolResult> act(String action, JsonMap more) =>
      kit.kit.call('screen', {'action': action, ...more}, id: 'c');

  group('opening', () {
    test('says at once that the phone is locked', () async {
      expect((await kit.kit.card('screen', opening('Chat'))).obstacle, isNull);
      kit.screen.isLocked = true;
      final card = await kit.kit.card('screen', opening('Chat'));
      expect(card.obstacle, 'The phone is locked.');
      // For the card of a routine, which may use the app some other time.
      expect(card.grants, isNotEmpty);
    });

    test('says what can happen there and is decided on the phone', () async {
      final card = await openAsked(
        'My Bank',
        page([words(1, 'Hello')], appId: 'com.my.bank', app: 'My Bank'),
      );
      expect(card.isDecidedOnPhone, isTrue);
      expect(card.action, contains('“My Bank” is about your money'));
      expect(card.grants.keys, ['open_app com.my.bank']);
      final chat = await kit.kit.card('screen', opening('Chat'));
      expect(chat.isDecidedOnPhone, isFalse);
    });

    test('does nothing when no card has named it', () async {
      expect(
        (await kit.kit.call('screen', opening('My Bank'), id: 'x')).text,
        contains('decides about My Bank by name'),
      );
      await kit.kit.card('screen', opening('Chat'), id: 'x');
      final other = await kit.kit.call('screen', opening('Store'), id: 'x');
      expect(other.isError, isTrue);
      expect(kit.deeds, isEmpty);
    });

    test('the one in front is asked about once its name is known', () async {
      await openAsked('Settings', page([words(1, 'Apps')], appId: _settings));
      kit.screen.view = page(
        [words(1, 'Accessibility')],
        appId: rights,
        app: 'Settings',
        care: AppCare.rights,
      );
      final look = await kit.call('look');
      expect(look.text, contains('the user decides about it'));
      final card = await kit.kit.card('screen', opening('current'), id: 'n');
      expect(card.isDecidedOnPhone, isTrue);
      expect(card.action, contains('“Permissions and security”'));
      expect(card.grants.keys, ['open_app $rights']);
      final seen = await kit.kit.ok('screen', opening('current'), id: 'n');
      expect(seen, contains('Accessibility'));
    });

    test('the tool open keeps to the same', () async {
      final tools = ToolKit([OpenTool()], phone: kit.phone);
      const call = {'action': 'app', 'target': 'My Bank'};
      expect(
        await tools.refused('open', call),
        contains('decides about My Bank by name'),
      );
      final card = await tools.card('open', call, id: 'c');
      expect(card.isDecidedOnPhone, isTrue);
      expect(card.action, contains('is about your money'));
      expect((await tools.call('open', call, id: 'c')).isError, isFalse);
    });

    test('whoever gives rights or runs commands reaches programs', () async {
      await openAsked(
        'Termux',
        page([words(1, 'Ready')], appId: 'com.termux', app: 'Termux'),
      );
      expect(kit.kit.tools.screenReach, ScreenReach.programs);
    });
  });

  group('a step that cannot be undone', () {
    ScreenElement toggle(int id, String name, {bool isOn = false}) =>
        ScreenElement(
          id: id,
          kind: 'switch',
          x: 900,
          y: 1000,
          width: 100,
          height: 60,
          description: name,
          isChecked: isOn,
          isClickable: true,
        );

    ScreenView store(List<ScreenElement> elements) => page(
      elements,
      appId: 'com.store',
      app: 'Store',
      care: AppCare.installs,
    );

    test('is asked about each time and pressed once', () async {
      await openAsked(
        'Store',
        store([words(1, 'Clock'), button(2, 'Install')]),
      );
      for (final (action, more) in [
        ('tap', {'find': 'Install'}),
        ('long_press', {'find': 'Install'}),
        ('double_tap', {'find': 'Install'}),
        ('send', {'find': 'Install'}),
      ]) {
        final tried = await kit.call(action, more);
        expect(tried.text, contains('Use the action confirm'), reason: action);
      }
      final point = await kit.call('tap', {'x': 100, 'y': 100});
      expect(point.text, contains('instead of a point'));
      final card = await ask('confirm', {'find': 'Install'});
      expect(card.action, contains('“Install”'));
      expect(card.kept, isEmpty);
      expect((await act('confirm', {'find': 'Install'})).isError, isFalse);
      expect((await kit.call('tap', {'find': 'Install'})).isError, isTrue);
      expect(kit.deeds.where((it) => it.startsWith('tap')), ['tap 2']);
    });

    test('is not done on a page that changed meanwhile', () async {
      await openAsked(
        'Store',
        store([words(1, 'Clock', y: 900), button(2, 'Install')]),
      );
      await ask('confirm', {'find': 'Install'});
      kit.screen.view = store([
        words(1, 'Something else', y: 900),
        button(2, 'Install'),
      ]);
      final done = await act('confirm', {'find': 'Install'});
      expect(done.text, contains('says something else'));
      expect(kit.deeds.where((it) => it.startsWith('tap')), isEmpty);
    });

    test('where rights are given it is every switch and its row', () {
      final row = button(3, null, x: 540, width: 1000, inside: ['Camera']);
      final view = page(
        [
          row,
          toggle(4, 'Camera'),
          button(5, 'Continue', y: 1500),
          button(6, 'Cancel', y: 1700),
          const ScreenElement(
            id: 7,
            kind: 'row',
            x: 500,
            y: 2000,
            width: 1000,
            height: 90,
            inside: ['Special access'],
            isClickable: true,
          ),
        ],
        appId: rights,
        care: AppCare.rights,
      );
      expect(
        [
          for (final it in view.elements)
            if (changesOn(it, view)) it.id,
        ],
        [3, 4, 5],
      );
    });

    test('in a bank a plain yes is about money', () {
      final view = page(
        [button(1, 'Confirm'), button(2, 'Send', y: 1300), words(3, 'Hello')],
        appId: 'com.my.bank',
        care: AppCare.money,
      );
      expect(
        [for (final it in view.elements) dealOn(it, view)],
        [ScreenDealKind.pay, ScreenDealKind.pay, null],
      );
    });

    test('a secret is not uncovered by a tap, in any language', () {
      final view = page(
        [
          for (final (id, name) in const [
            (1, 'Show password'),
            (2, 'Kopieren'),
            (3, 'Mostrar contraseña'),
            (4, '显示密码'),
            (5, null),
            (6, 'Settings'),
          ])
            button(id, name, y: 200 * id),
        ],
        appId: 'org.vault',
        care: AppCare.secrets,
      );
      expect(
        [
          for (final it in view.elements)
            if (dealOn(it, view) == ScreenDealKind.confirm) it.id,
        ],
        [1, 2, 3, 4, 5],
      );
    });

    test('in the settings that everybody may use, resetting is one', () {
      final view = page([
        button(1, 'Reset all'),
        button(2, 'Volume', y: 1300),
      ], appId: _settings);
      expect(
        [for (final it in view.elements) changesOn(it, view)],
        [true, false],
      );
      final chat = page([button(1, 'Delete')]);
      expect(changesOn(chat.elements.single, chat), isFalse);
    });
  });

  group('a password the user has given', () {
    const password = ScreenElement(
      id: 5,
      kind: 'text field',
      x: 400,
      y: 900,
      width: 700,
      height: 100,
      description: 'Password',
      isEditable: true,
      isPassword: true,
    );

    /// The runtime adds what it found in the message.
    const found = {
      'find': 'Password',
      'after': 'my password is',
      'secret': 'example-words',
    };

    test('is typed after a card that does not have it', () async {
      await kit.open([password]);
      final card = await ask('type_secret', found);
      expect(card.action, contains('“Password”'));
      expect(card.action, contains('13'));
      final said = '${card.action} ${card.explanation} ${card.facts.content}';
      expect(said, isNot(contains('example-words')));
      final typed = await act('type_secret', found);
      expect(typed.isError, isFalse, reason: typed.text);
      expect(typed.text, isNot(contains('example-words')));
      expect(kit.deeds.last, 'type 5 example-words true');
    });

    test('goes nowhere without a card, or into another field', () async {
      await kit.open([password]);
      expect((await act('type_secret', found)).isError, isTrue);
      await ask('type_secret', found);
      kit.screen.view = page([field(5, 'Password hint')]);
      expect((await act('type_secret', found)).isError, isTrue);
      expect(kit.deeds.where((it) => it.startsWith('type')), isEmpty);
    });

    test('is asked for only when the user has written it', () async {
      await kit.open([password]);
      final card = act('type_secret', {'find': 'Password', 'after': 'it is'});
      expect((await card).text, contains('in no message of the user'));
    });
  });

  test('the last apps can be shown', () async {
    await kit.open([words(1, 'Hi')]);
    await kit.call('press', {'key': 'recents'});
    expect(kit.deeds.last, contains('recents'));
  });
}

const String _settings = 'com.android.settings';
