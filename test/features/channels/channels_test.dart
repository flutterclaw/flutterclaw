import 'dart:async';
import 'dart:convert';

import 'package:fc_design/fc_design.dart';
import 'package:fc_native/fc_native.dart' show NativeUnlock;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/features/channels/channel_page.dart';
import 'package:flutterclaw/words/trouble_words.dart';

import 'channels_world.dart';

// Built here, so that no file holds something that looks like a real secret.
final _telegram = '${'1' * 9}:${'A' * 35}';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

const _groupPlace = Place(
  covers: [
    SettingsCover([
      ChannelsSpot(),
      ChannelSpot('telegram'),
      ChannelGroupSpot('telegram', '-100'),
    ]),
  ],
);

Future<void> _open(
  WidgetTester tester,
  TestApp app,
  Place at, {
  Size size = const Size(393, 2400),
}) => app.pump(
  tester,
  at: at,
  look: FcLook(
    DesignLanguage.glass,
    size: size,
    padding: const EdgeInsets.only(top: 59, bottom: 34),
  ),
);

Finder get _connect => find.widgetWithText(FcButton, words.channelsConnect);

bool _canConnect(WidgetTester tester) =>
    tester.widget<FcButton>(_connect).onPressed != null;

void main() {
  group('the list', () {
    testWidgets('shows who waits, what is connected and what can be', (
      tester,
    ) async {
      final app = channelsApp();
      await _open(tester, app, channelsList);
      expect(find.text(words.channelsPersonWaits('Ben')), findsOneWidget);
      expect(find.textContaining('@molty_bot'), findsOneWidget);
      expect(find.textContaining(words.channelsAttention), findsOneWidget);
      expect(find.text(words.channelsAboutDiscord), findsOneWidget);
      expect(find.text(words.channelsBackgroundIos), findsOneWidget);
    });

    testWidgets('Android is sent to the settings of this phone', (
      tester,
    ) async {
      final app = channelsApp(isAndroid: true);
      await _open(tester, app, channelsList);
      await _tap(tester, find.text(words.channelsBackgroundSetUp));
      expect(
        app.navigator.place.covers.single.trail.last,
        const ThisPhoneSpot(),
      );
    });

    testWidgets('says so when this phone is no server', (tester) async {
      final app = channelsApp(isAndroid: true);
      app.thisPhone.settings['energy.mode'] = 'open';
      app.outside.isFree = false;
      await _open(tester, app, channelsList);
      expect(find.text(words.serverSwitchOff), findsOneWidget);
      expect(find.text(words.serverBatteryHeldWhy), findsNothing);
    });
  });

  group('connecting', () {
    Place at(String id) => channelPlace(id);

    TestApp fresh() {
      final app = channelsApp();
      app.thisPhone.channels.put(
        const ChannelView(
          id: 'telegram',
          name: 'Telegram',
          isConfigured: false,
          isEnabled: false,
          state: 'off',
        ),
      );
      return app;
    }

    testWidgets('Telegram: BotFather, then the token', (tester) async {
      final app = fresh();
      await _open(tester, app, at('telegram'));
      await _tap(tester, find.text(words.channelsOpenBotFather));
      expect(app.outside.calls, ['open https://t.me/BotFather']);
      expect(_canConnect(tester), isFalse);
      await tester.enterText(find.byType(EditableText), 'nonsense');
      await tester.pumpAndSettle();
      expect(find.text(words.channelsNotTelegramToken), findsOneWidget);
      expect(_canConnect(tester), isFalse);
      await tester.enterText(find.byType(EditableText), 'Token: $_telegram');
      await tester.pumpAndSettle();
      await tester.tap(_connect);
      await tester.tap(_connect);
      await tester.pumpAndSettle();
      expect(app.thisPhone.calls.where((call) => call.startsWith('save')), [
        'save telegram ',
      ]);
      expect(find.text(words.channelsWho), findsOneWidget);
    });

    testWidgets('a switch is saved as on or off', (tester) async {
      final app = fresh();
      await _open(tester, app, at('telegram'));
      await tester.enterText(find.byType(EditableText), _telegram);
      await _tap(tester, find.text(words.channelsRemoveWebhook));
      await _tap(tester, _connect);
      expect(app.thisPhone.channels.settings['telegram'], {
        'remove_webhook': true,
      });
    });

    testWidgets('a refusal says what helps, and never repeats the token', (
      tester,
    ) async {
      final app = fresh();
      await _open(tester, app, at('telegram'));
      await tester.enterText(find.byType(EditableText), _telegram);
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(
        TroubleKind.rejected,
        detail: 'A sentence for the log.',
        reason: 'tokenRejected',
      );
      await _tap(tester, _connect);
      expect(find.text(words.channelsRefusedTelegramToken), findsOneWidget);
      app.thisPhone.nextTrouble = Trouble(
        TroubleKind.rejected,
        detail: 'Odd answer to $_telegram',
      );
      await _tap(tester, _connect);
      expect(
        find.text(words.channelsDetails('Odd answer to …')),
        findsOneWidget,
      );
      app.thisPhone.nextTrouble = const Trouble(
        TroubleKind.notReady,
        reason: 'unreachable',
        detail: 'Telegram is unreachable',
      );
      await _tap(tester, _connect);
      expect(find.text(words.channelsCantReach('Telegram')), findsOneWidget);
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        _telegram,
      );
      // What was typed can be right all the same.
      await _tap(tester, find.text(words.channelsSaveForLater));
      final channel = app.thisPhone.channels.all.value.firstWhere(
        (channel) => channel.id == 'telegram',
      );
      expect(channel.isConfigured, isTrue);
      expect(find.text(words.channelsAnswer), findsOneWidget);
    });

    testWidgets('Discord: the invite link appears with the token', (
      tester,
    ) async {
      final app = channelsApp();
      await _open(tester, app, at('discord'));
      expect(find.text(words.channelsDiscordIntent), findsOneWidget);
      expect(find.text(words.channelsAddToServer), findsNothing);
      final id = base64Url.encode(utf8.encode('123456789012345678'));
      await tester.enterText(find.byType(EditableText), '$id.ab.cd');
      await tester.pumpAndSettle();
      await _tap(tester, find.text(words.channelsAddToServer));
      expect(
        app.outside.calls.single,
        contains('client_id=123456789012345678'),
      );
      await _tap(tester, _connect);
      // Still offered after connecting, when it is needed.
      expect(find.text(words.channelsAddToServer), findsOneWidget);
    });

    testWidgets('Slack: the manifest is copied, two tokens are asked', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.put(
        const ChannelView(
          id: 'slack',
          name: 'Slack',
          isConfigured: false,
          isEnabled: false,
          state: 'off',
        ),
      );
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      await _open(tester, app, at('slack'));
      await _tap(tester, find.text(words.channelsCopyManifest));
      expect(copied.single, contains('socket_mode_enabled'));
      await tester.enterText(
        find.byType(EditableText).at(0),
        'xoxb-${'1' * 12}',
      );
      await tester.pumpAndSettle();
      expect(_canConnect(tester), isFalse);
      await tester.enterText(
        find.byType(EditableText).at(1),
        'xapp-${'1' * 12}',
      );
      await tester.pumpAndSettle();
      expect(_canConnect(tester), isTrue);
    });

    testWidgets('Signal: an address, a number and perhaps a sign-in', (
      tester,
    ) async {
      final app = channelsApp();
      await _open(tester, app, at('signal'));
      await tester.enterText(
        find.byType(EditableText).at(0),
        '192.168.1.10:8080',
      );
      await tester.enterText(
        find.byType(EditableText).at(1),
        '+34 600 000 000',
      );
      await tester.pumpAndSettle();
      expect(find.text(words.channelsNotPrivate), findsNothing);
      await _tap(tester, _connect);
      expect(app.thisPhone.channels.settings['signal'], {
        'url': 'http://192.168.1.10:8080',
        'number': '+34600000000',
      });
    });

    testWidgets('Signal: a server without encryption works, and that is said', (
      tester,
    ) async {
      final app = channelsApp();
      await _open(tester, app, at('signal'));
      await tester.enterText(
        find.byType(EditableText).at(0),
        'http://signal.example.com:8080',
      );
      await tester.enterText(find.byType(EditableText).at(1), '+34600000000');
      await tester.pumpAndSettle();
      expect(find.text(words.channelsNotPrivate), findsOneWidget);
      final fields = tester.widgetList<FcFieldRow>(find.byType(FcFieldRow));
      expect(fields.map((field) => field.error), everyElement(isNull));
      await tester.shoot('channels/not encrypted');
      await _tap(tester, _connect);
      expect(
        app.thisPhone.channels.settings['signal']!['url'],
        'http://signal.example.com:8080',
      );
    });

    testWidgets('a messenger nobody wrote help for still works', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.all.value = [
        ...app.thisPhone.channels.all.value,
        const ChannelView(
          id: 'matrix',
          name: 'Matrix',
          isConfigured: false,
          isEnabled: false,
          state: 'off',
        ),
      ];
      app.thisPhone.channels.fields['matrix'] = const [
        ChannelField(key: 'room', label: 'Room', help: 'The room to join.'),
      ];
      await _open(tester, app, at('matrix'));
      expect(find.text('Room'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '#home');
      await tester.pumpAndSettle();
      await _tap(tester, _connect);
      expect(app.thisPhone.channels.settings['matrix'], {'room': '#home'});
    });
  });

  group('a connected messenger', () {
    testWidgets('is named once, by the page or by its bar', (tester) async {
      String barOf(String id) => tester
          .widget<FcPage>(
            find.descendant(
              of: find.byWidgetPredicate(
                (page) => page is ChannelPage && page.channelId == id,
              ),
              matching: find.byType(FcPage),
            ),
          )
          .title;

      final app = channelsApp();
      app.thisPhone.channels.put(
        const ChannelView(
          id: 'signal',
          name: 'Signal',
          isConfigured: true,
          isEnabled: true,
          state: 'connected',
        ),
      );
      await app.pump(
        tester,
        at: channelPlace('signal'),
        look: AppLooks.smallest,
      );
      expect(find.text('Signal').hitTestable(), findsOneWidget);
      expect(barOf('signal'), isEmpty);
      await tester.drag(find.byType(ChannelPage), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(barOf('signal'), 'Signal');

      // The page says whom one writes to, so the bar says where.
      app.navigator.place = channelPlace('telegram');
      await tester.pumpAndSettle();
      expect(find.text('@molty_bot'), findsOneWidget);
      expect(barOf('telegram'), 'Telegram');
    });

    testWidgets('that needs attention can be tried again', (tester) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('slack'));
      expect(
        find.text(
          words.channelsDetails('Slack has ended the access of this app.'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.text(words.appTryAgain));
      expect(app.thisPhone.calls, ['slack true']);
      expect(find.text(words.channelsBroken('Slack')), findsNothing);
    });

    testWidgets('whose agent was deleted asks for another one', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels
        ..settings['telegram'] = {'agent': 'gone'}
        ..put(
          const ChannelView(
            id: 'telegram',
            name: 'Telegram',
            isConfigured: true,
            isEnabled: true,
            state: 'needs_attention',
            fault: ChannelFault.agentMissing,
            faultDetails: ['gone'],
          ),
        );
      await _open(tester, app, channelsList);
      expect(find.textContaining(words.channelsNoAgent), findsOneWidget);
      app.navigator.place = channelPlace('telegram');
      await tester.pumpAndSettle();
      expect(find.text(words.channelsFaultAgent('Telegram')), findsOneWidget);
      await _tap(tester, find.widgetWithText(FcButton, words.channelsNoAgent));
      await _tap(tester, find.text('Nova'));
      expect(app.thisPhone.channels.settings['telegram']!['agent'], 'nova');
    });

    testWidgets('leads to the page where Discord has the switch', (
      tester,
    ) async {
      final app = channelsApp();
      const page = 'https://discord.com/developers/applications/1/bot';
      app.thisPhone.channels.put(
        const ChannelView(
          id: 'discord',
          name: 'Discord',
          isConfigured: true,
          isEnabled: true,
          // It goes on in direct messages, and still needs the owner.
          state: 'connected',
          fault: ChannelFault.messageContentIntent,
          faultDetails: [page],
        ),
      );
      await _open(tester, app, channelPlace('discord'));
      expect(find.text(words.channelsRefusedIntent), findsOneWidget);
      expect(find.text(words.channelsAttention), findsOneWidget);
      await _tap(tester, find.text(words.channelsOpenPage('Discord')));
      expect(app.outside.calls, ['open $page']);
    });

    testWidgets('people have their name and their id', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels
        ..requests.value = const []
        ..settings['telegram'] = {
          'allow_from': ['2', '3'],
          'groups': {
            '-100': {'enabled': true, 'allow_from': <String>[]},
          },
        }
        ..put(
          const ChannelView(
            id: 'telegram',
            name: 'Telegram',
            isConfigured: true,
            isEnabled: true,
            state: 'connected',
            names: {'2': 'Ana', '-100': 'Family'},
          ),
        );
      await _open(tester, app, channelPlace('telegram'));
      final ana = find.ancestor(
        of: find.textContaining('Ana'),
        matching: find.byType(FcRow),
      );
      expect(
        find.descendant(of: ana, matching: find.textContaining('2')),
        findsOneWidget,
      );
      expect(find.textContaining('Family'), findsOneWidget);
      expect(find.textContaining(words.channelsGroupSome(0)), findsOneWidget);
      expect(find.textContaining(words.channelsGroupsText), findsNothing);
      await _tap(tester, find.bySemanticsLabel(RegExp('Ana')).last);
      await _tap(tester, find.text(words.channelsMe));
      expect(
        find.text(words.channelsMeText('Ana (2)', 'Telegram')),
        findsOneWidget,
      );
    });

    testWidgets('“This is me” lets in and makes an owner', (tester) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.text(words.channelsMe));
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, find.text(words.channelsMe).last);
      expect(app.thisPhone.calls, ['sender sender-1 true me']);
      expect(app.thisPhone.channels.settings['telegram']!['owners'], [
        '5521007',
      ]);
      expect(find.text(words.channelsOwners), findsOneWidget);
    });

    testWidgets('asks who it is once while nobody has said it', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels
        ..put(
          const ChannelView(
            id: 'telegram',
            name: 'Telegram',
            isConfigured: true,
            isEnabled: true,
            state: 'connected',
            isOwnerKnown: false,
            unclaimed: ['5521007'],
          ),
        )
        ..settings['telegram'] = {
          'allow_from': ['5521007'],
        }
        ..requests.value = [
          SenderRequest(
            id: 'sender-1',
            channel: 'telegram',
            senderId: '5521007',
            code: 'K7Q2',
            senderName: 'Ben',
            mayBeOwner: true,
            isAnswered: true,
            preview: 'Remind me',
            createdAt: DateTime.utc(2026),
          ),
        ];
      await _open(tester, app, channelPlace('telegram'));
      expect(find.text(words.channelsMeTitle), findsOneWidget);
      expect(find.text(words.channelsMe), findsOneWidget);
      expect(find.text(words.channelsWhichOn('Telegram')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await _tap(tester, find.text(words.channelsMe));
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, find.text(words.channelsMe).last);
      expect(app.thisPhone.calls, ['sender sender-1 true me']);
      expect(find.text(words.channelsMeTitle), findsNothing);
      expect(find.text(words.channelsOwners), findsOneWidget);
    });

    testWidgets('who may write is chosen and people are removed', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'owners': ['1'],
        'allow_from': ['1', '2'],
        'groups': {
          '-100': {'require_mention': true},
        },
      };
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.text(words.channelsPolicyList));
      expect(
        app.thisPhone.channels.settings['telegram']!['dm_policy'],
        'allowlist',
      );
      await _tap(tester, find.bySemanticsLabel(words.channelsMoreOf('2')));
      await _tap(tester, find.text(words.appRemove));
      expect(app.thisPhone.channels.settings['telegram']!['allow_from'], ['1']);
    });

    testWidgets('a group has a page with all that can be set for it', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'owners': ['1'],
        'groups': {
          '-100': {'require_mention': true},
        },
      };
      Object? rules() =>
          (app.thisPhone.channels.settings['telegram']!['groups']
              as Map)['-100'];
      await _open(tester, app, channelPlace('telegram'));
      // Without `enabled` the runtime does not answer there.
      expect(find.text(words.channelsOff), findsOneWidget);
      await _tap(tester, find.textContaining('-100'));
      expect(
        app.navigator.place.covers.single.trail.last,
        const ChannelGroupSpot('telegram', '-100'),
      );
      await _tap(tester, find.text(words.channelsGroupAnswer));
      expect(rules(), {'require_mention': true, 'enabled': true});
      final note = words.channelsTelegramPrivacy;
      expect(find.text(note), findsNothing);
      await _tap(tester, find.text(words.channelsGroupMention));
      // Telegram keeps them from the bot until its owner changes that.
      expect(find.text(note), findsOneWidget);

      expect(find.text(words.channelsGroupSameAgent), findsOneWidget);
      await _tap(
        tester,
        find.text(app.thisPhone.agents.all.value.first.name).last,
      );
      await _tap(tester, find.text('Nova'));
      expect(find.text(words.channelsGroupOwnAgent), findsOneWidget);

      await _tap(tester, find.text(words.channelsGroupList));
      expect(find.text(words.channelsGroupNobody), findsOneWidget);
      await _tap(tester, find.text(words.channelsAddPerson));
      await tester.enterText(find.byType(EditableText), '5521007');
      await tester.pump();
      await _tap(tester, find.text(words.channelsAddNow));
      expect(rules(), {
        'require_mention': false,
        'enabled': true,
        'agent': 'nova',
        'allow_from': ['5521007'],
      });
      await tester.shoot('channels/group');
      // The list is there again after a change of mind.
      await _tap(tester, find.text(words.channelsGroupEverybody));
      expect((rules()! as Map)['allow_from'], isNull);
      await _tap(tester, find.text(words.channelsGroupList));
      expect((rules()! as Map)['allow_from'], ['5521007']);

      await _tap(tester, find.text(words.channelsGroupRemove));
      await _tap(tester, find.text(words.appRemove));
      expect(rules(), isNull);
      expect(
        app.navigator.place.covers.single.trail.last,
        const ChannelSpot('telegram'),
      );
    });

    testWidgets('a change of a group that fails is said and stays undone', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'groups': {
          '-100': {'enabled': true},
        },
      };
      await _open(tester, app, _groupPlace);
      bool answers() => tester
          .widget<FcSwitchRow>(
            find.widgetWithText(FcSwitchRow, words.channelsGroupAnswer),
          )
          .value;
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, find.text(words.channelsGroupAnswer));
      expect(find.text(words.troubleBroken), findsOneWidget);
      expect(answers(), isTrue);

      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, find.text(words.channelsGroupList));
      expect(find.text(words.channelsAddPerson), findsNothing);
    });

    testWidgets('a second tap on “Everybody” does not forget the list', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'groups': {
          '-100': {
            'enabled': true,
            'allow_from': ['7', '8'],
          },
        },
      };
      await _open(tester, app, _groupPlace);
      await _tap(tester, find.text(words.channelsGroupEverybody));
      await _tap(tester, find.text(words.channelsGroupEverybody));
      await _tap(tester, find.text(words.channelsGroupList));
      expect(app.thisPhone.channels.settings['telegram']!['groups'], {
        '-100': {
          'enabled': true,
          'allow_from': ['7', '8'],
        },
      });
    });

    testWidgets('a group stays on its page until it is removed', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'groups': {
          '-100': {'enabled': true},
        },
      };
      await _open(tester, app, _groupPlace);
      Future<Completer<void>> remove() async {
        await _tap(tester, find.text(words.channelsGroupRemove));
        final saved = Completer<void>();
        app.thisPhone.delay = saved.future;
        await tester.tap(find.text(words.appRemove));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(words.channelsGroupGone), findsNothing);
        expect(find.text(words.channelsGroupAnswer), findsOneWidget);
        return saved;
      }

      var saved = await remove();
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      saved.complete();
      await tester.pumpAndSettle();
      expect(find.text(words.troubleBroken), findsOneWidget);
      expect(find.text(words.channelsGroupAnswer), findsOneWidget);

      saved = await remove();
      saved.complete();
      await tester.pump();
      expect(find.text(words.channelsGroupGone), findsNothing);
      await tester.pumpAndSettle();
      expect(
        app.navigator.place.covers.single.trail.last,
        const ChannelSpot('telegram'),
      );
    });

    testWidgets('a person, a group and the user are added by hand', (
      tester,
    ) async {
      final app = channelsApp();
      Map<String, Object?> saved() =>
          app.thisPhone.channels.settings['telegram']!;
      app.thisPhone.channels
        ..requests.value = const []
        ..settings['telegram'] = {
          'allow_from': ['1234'],
        };
      await _open(tester, app, channelPlace('telegram'));
      Future<void> type(String text) async {
        await tester.enterText(find.byType(EditableText), text);
        await tester.pump();
        await _tap(tester, find.text(words.channelsAddNow));
      }

      await _tap(tester, find.text(words.channelsAddPerson));
      await type('@ana');
      expect(find.text(words.channelsNotTelegramPerson), findsOneWidget);
      await tester.shoot('channels/add_person');
      await type('1234');
      expect(find.text(words.channelsAlready), findsOneWidget);
      expect(app.thisPhone.calls, isEmpty);
      await type('5678');
      expect(saved()['allow_from'], ['1234', '5678']);

      await _tap(tester, find.text(words.channelsAddGroup));
      await type('https://t.me/c/1234567890/12');
      expect(saved()['groups'], {
        '-1001234567890': {'enabled': true, 'require_mention': true},
      });

      await _tap(tester, find.text(words.channelsAddOwner));
      await type('9876');
      expect(saved()['owners'], isNull, reason: 'it asks once more');
      await _tap(tester, find.text(words.channelsMe));
      expect(saved()['owners'], ['9876']);
    });

    testWidgets('another agent answers', (tester) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('telegram'));
      final agent = app.thisPhone.agents.all.value.first.name;
      await _tap(tester, find.text(agent));
      await _tap(tester, find.text('Nova'));
      expect(app.thisPhone.channels.settings['telegram']!['agent'], 'nova');
    });

    testWidgets('one who is removed comes back with Undo', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'owners': ['1'],
        'allow_from': ['2', '3'],
        'groups': {
          '-100': {'require_mention': false},
        },
      };
      Map<String, Object?> saved() =>
          app.thisPhone.channels.settings['telegram']!;
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.bySemanticsLabel(words.channelsMoreOf('2')));
      await _tap(tester, find.text(words.appRemove));
      expect(saved()['allow_from'], ['3']);
      await _tap(tester, find.text(words.appUndo));
      expect(saved()['allow_from'], ['3', '2']);
      expect(saved()['owners'], ['1']);
      await tester.longPress(find.textContaining('-100').first);
      await tester.pumpAndSettle();
      await _tap(tester, find.text(words.appRemove));
      expect((saved()['groups']! as Map)['-100'], isNull);
      await _tap(tester, find.text(words.appUndo));
      expect((saved()['groups']! as Map)['-100'], {'require_mention': false});
    });

    testWidgets('one who is removed comes back also from another page', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'owners': ['1'],
        'allow_from': ['2', '3'],
      };
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.bySemanticsLabel(words.channelsMoreOf('2')));
      await _tap(tester, find.text(words.appRemove));
      app.navigator.place = const Place().covered(
        const SettingsCover([ChannelsSpot()]),
      );
      await tester.pumpAndSettle();
      expect(find.text(words.channelsWho), findsNothing);
      await tester.tap(find.text(words.appUndo));
      await tester.pumpAndSettle();
      expect(app.thisPhone.channels.settings['telegram']!['allow_from'], [
        '3',
        '2',
      ]);
    });

    testWidgets('what was tapped last is saved also when the page is left', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'groups': {
          '-100': {'enabled': true},
        },
      };
      await _open(tester, app, _groupPlace);
      final first = Completer<void>();
      app.thisPhone.delay = first.future;
      await tester.tap(find.text(words.channelsGroupAnswer));
      await tester.pump();
      await tester.tap(find.text(words.channelsGroupMention));
      await tester.pump();
      app.navigator.place = const Place().covered(
        const SettingsCover([ChannelsSpot()]),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text(words.channelsWho), findsNothing);
      first.complete();
      await tester.pumpAndSettle();
      expect(app.thisPhone.channels.settings['telegram']!['groups'], {
        '-100': {'enabled': false, 'require_mention': false},
      });
    });

    testWidgets('making somebody an owner asks first', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'allow_from': ['2'],
      };
      app.thisPhone.channels.requests.value = const [];
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.bySemanticsLabel(words.channelsMoreOf('2')));
      await _tap(tester, find.text(words.channelsMe));
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, find.text(words.channelsMe).last);
      expect(app.thisPhone.channels.settings['telegram']!['owners'], ['2']);
    });

    testWidgets('a locked app lets in only whom its owner lets in', (
      tester,
    ) async {
      final app = channelsApp();
      Map<String, Object?> saved() =>
          app.thisPhone.channels.settings['telegram']!;
      app.thisPhone.channels
        ..requests.value = const []
        ..settings['telegram'] = {
          'allow_from': ['2'],
        };
      app.lockAgainst(NativeUnlock.cancelled);
      await _open(tester, app, channelPlace('telegram'));
      Future<void> makeOwner() async {
        await _tap(tester, find.bySemanticsLabel(words.channelsMoreOf('2')));
        await _tap(tester, find.text(words.channelsMe));
        await _tap(tester, find.text(words.channelsMe).last);
      }

      Future<void> addPerson() async {
        await _tap(tester, find.text(words.channelsAddPerson));
        await tester.enterText(find.byType(EditableText), '5678');
        await tester.pump();
        await _tap(tester, find.text(words.channelsAddNow));
      }

      await makeOwner();
      await addPerson();
      expect(app.owner.asked, hasLength(2));
      expect(app.thisPhone.calls, isEmpty);
      app.owner.person = NativeUnlock.yes;
      await addPerson();
      expect(saved()['allow_from'], ['2', '5678']);
      await makeOwner();
      expect(saved()['owners'], ['2']);
    });

    testWidgets('it asks which account is the user’s until that is known', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels
        ..requests.value = const []
        ..settings['telegram'] = {
          'allow_from': ['2', '3'],
        }
        ..put(
          const ChannelView(
            id: 'telegram',
            name: 'Telegram',
            isConfigured: true,
            isEnabled: true,
            state: 'connected',
            unclaimed: ['2', '3'],
          ),
        );
      final question = find.text(words.channelsWhichOn('Telegram'));
      await _open(tester, app, channelPlace('telegram'));
      await tester.shoot('channels/which_is_you');
      // Taking one away is no answer.
      await _tap(tester, find.bySemanticsLabel(words.channelsMoreOf('3')));
      await _tap(tester, find.text(words.appRemove));
      expect(question, findsOneWidget);
      await _tap(tester, question);
      await _tap(tester, find.text(words.channelsWhichNone));
      expect(app.thisPhone.channels.settings['telegram']!['owners'], isEmpty);
      expect(question, findsNothing);
    });

    testWidgets('changes made while one is saved all count, and keep who was '
        'let in elsewhere', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels.settings['telegram'] = {
        'owners': ['1'],
        'allow_from': ['2'],
      };
      await _open(tester, app, channelPlace('telegram'));
      // Let in from the inbox, which this page does not know yet.
      app.thisPhone.channels.settings['telegram'] = {
        'owners': ['1'],
        'allow_from': ['2', '7'],
      };
      final gate = Completer<void>();
      app.thisPhone.delay = gate.future;
      await tester.tap(find.text(words.channelsPolicyList));
      await tester.pump();
      await tester.tap(find.text(words.channelsProgress));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel(words.channelsMoreOf('2')));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text(words.appRemove));
      await tester.pump(const Duration(seconds: 1));
      gate.complete();
      await tester.pumpAndSettle();
      expect(app.thisPhone.channels.settings['telegram'], {
        'owners': ['1'],
        'allow_from': ['7'],
        'dm_policy': 'allowlist',
        'show_progress': false,
      });
    });

    testWidgets(
      'spoken answers to voice notes are on until somebody turns them off',
      (tester) async {
        final app = channelsApp();
        app.thisPhone.channels.settings['telegram'] = {
          'owners': ['1'],
        };
        await _open(tester, app, channelPlace('telegram'));
        await tester.ensureVisible(find.text(words.channelsVoiceReplies));
        await tester.tap(find.text(words.channelsVoiceReplies));
        await tester.pumpAndSettle();
        expect(
          app.thisPhone.channels.settings['telegram']!['voice_replies'],
          isFalse,
        );
        await tester.tap(find.text(words.channelsVoiceReplies));
        await tester.pumpAndSettle();
        expect(
          app.thisPhone.channels.settings['telegram']!['voice_replies'],
          isTrue,
        );
      },
    );

    testWidgets('right after connecting it says how to show who you are', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.requests.value = const [];
      await _open(tester, app, channelPlace('telegram'));
      expect(find.text(words.channelsFirst), findsOneWidget);
      await _tap(tester, find.text(words.channelsFirstOpen('Telegram')));
      // Nothing is made before the user has agreed.
      expect(
        find.text(words.channelsFirstLinkText('Telegram', 10)),
        findsOneWidget,
      );
      expect(app.thisPhone.calls, isEmpty);
      await _tap(tester, find.text(words.channelsFirstOpen('Telegram')).last);
      expect(app.thisPhone.calls, ['owner code of telegram']);
      expect(app.outside.calls, [
        'open https://t.me/molty_bot?start=${app.thisPhone.channels.code}',
      ]);
      // Nobody can show themselves when strangers get no answer.
      await _tap(tester, find.text(words.channelsPolicyList));
      expect(find.text(words.channelsFirst), findsNothing);
      expect(find.text(words.channelsNobody), findsOneWidget);
    });

    testWidgets('the link for the owner is made for nobody else', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.requests.value = const [];
      app.lockAgainst(NativeUnlock.cancelled);
      await _open(tester, app, channelPlace('telegram'));
      final open = find.text(words.channelsFirstOpen('Telegram'));
      await _tap(tester, open);
      await _tap(tester, find.text(words.appCancel));
      expect(app.owner.asked, isEmpty);
      await _tap(tester, open);
      await _tap(tester, open.last);
      expect(app.owner.asked, hasLength(1));
      expect(app.thisPhone.calls, isEmpty);
      expect(app.outside.calls, isEmpty);

      app.owner.person = NativeUnlock.yes;
      await _tap(tester, open);
      await _tap(tester, open.last);
      expect(app.outside.calls.single, contains('?start='));
    });

    testWidgets('a link that cannot be made is said, and opens nothing', (
      tester,
    ) async {
      final app = channelsApp();
      app.thisPhone.channels.requests.value = const [];
      await _open(tester, app, channelPlace('telegram'));
      final open = find.text(words.channelsFirstOpen('Telegram'));
      await _tap(tester, open);
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.unreachable);
      await _tap(tester, open.last);
      expect(app.outside.calls, isEmpty);
      expect(
        find.text(words.trouble(const Trouble(TroubleKind.unreachable))),
        findsOneWidget,
      );
    });

    testWidgets('it is paused', (tester) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.text(words.channelsAnswer));
      expect(app.thisPhone.calls, ['telegram false']);
      expect(find.textContaining(words.channelsPaused), findsOneWidget);
    });

    testWidgets('its settings are changed without typing the token again', (
      tester,
    ) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.text(words.channelsChange));
      await _tap(tester, find.text(words.channelsLinkPreviews));
      await _tap(tester, find.widgetWithText(FcButton, words.appSave));
      expect(app.thisPhone.channels.settings['telegram'], {
        'link_previews': true,
      });
      expect(find.text(words.channelsWho), findsOneWidget);
    });

    testWidgets('removing asks and leaves', (tester) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('telegram'));
      await _tap(tester, find.text(words.channelsRemove('Telegram')));
      expect(find.text(words.channelsRemoveText), findsOneWidget);
      await _tap(tester, find.text(words.appRemove));
      expect(app.thisPhone.calls, ['remove telegram']);
      expect(app.navigator.place.covers.single.trail, [const ChannelsSpot()]);
    });

    testWidgets('a change that fails is said and not shown', (tester) async {
      final app = channelsApp();
      await _open(tester, app, channelPlace('telegram'));
      app.thisPhone.nextTrouble = const Trouble(TroubleKind.broken);
      await _tap(tester, find.text(words.channelsPolicyOff));
      expect(find.text(words.troubleBroken), findsOneWidget);
      expect(app.thisPhone.channels.settings['telegram'], isNull);
    });
  });

  testWidgets('strangers with strange names fit, and many stay lazy', (
    tester,
  ) async {
    TestApp strange() {
      final app = channelsApp();
      app.thisPhone.channels.requests.value = [
        SenderRequest(
          id: 'r',
          channel: 'telegram',
          senderId: '42',
          code: 'AB12',
          senderName: '\u202eمرحبا 🦞 ${'very long ' * 12}',
          createdAt: DateTime.utc(2026),
        ),
      ];
      app.thisPhone.channels.settings['telegram'] = {
        'allow_from': [for (var i = 0; i < 500; i++) 'person $i'],
      };
      return app;
    }

    for (final at in [channelsList, channelPlace('telegram')]) {
      await strange().pump(tester, at: at, look: AppLooks.smallest);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('\u202e'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
    await _open(tester, strange(), channelPlace('telegram'));
    expect(find.textContaining('person ').evaluate().length, lessThan(100));
  });

  testWidgets('a refusal leaves room on a small phone with huge text', (
    tester,
  ) async {
    final app = channelsApp();
    app.thisPhone.channels.put(
      const ChannelView(
        id: 'telegram',
        name: 'Telegram',
        isConfigured: false,
        isEnabled: false,
        state: 'off',
      ),
    );
    await app.pump(
      tester,
      at: channelPlace('telegram'),
      look: const FcLook(
        DesignLanguage.material,
        size: Size(320, 569),
        textScale: 3.1,
        padding: EdgeInsets.only(top: 24),
      ),
    );
    final field = find.byType(EditableText);
    await tester.scrollUntilVisible(
      field,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field, _telegram);
    await tester.pumpAndSettle();
    app.thisPhone.nextTrouble = const Trouble(
      TroubleKind.rejected,
      reason: 'webhookSet',
    );
    await tester.tap(_connect);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getTopLeft(find.byType(FcBanner).last).dy, greaterThan(150));
  });

  testWidgets('targets and labels, and nothing moves at rest', (tester) async {
    final handle = tester.ensureSemantics();
    for (final (look, guideline) in [
      (AppLooks.material, androidTapTargetGuideline),
      (AppLooks.glass, iOSTapTargetGuideline),
    ]) {
      for (final at in [
        channelsList,
        channelPlace('telegram'),
        channelPlace('discord'),
      ]) {
        await channelsApp().pump(tester, at: at, look: look);
        await expectLater(tester, meetsGuideline(guideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox());
      }
    }
    handle.dispose();
  });
}
