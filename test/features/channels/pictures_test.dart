import 'package:fc_design/fc_design.dart' show DesignLanguage;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'channels_world.dart';

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

void main() {
  for (final (name, at, looks) in [
    ('list', channelsList, AppLooks.all),
    ('telegram', channelPlace('telegram'), AppLooks.all),
    ('attention', channelPlace('slack'), _small),
    ('discord', channelPlace('discord'), _small),
    ('signal', channelPlace('signal'), _small),
    ('whatsapp', channelPlace('whatsapp'), _small),
    (
      'telegram group',
      const Place(
        covers: [
          SettingsCover([
            ChannelsSpot(),
            ChannelSpot('telegram'),
            ChannelGroupSpot('telegram', '-1002233'),
          ]),
        ],
      ),
      _small,
    ),
  ]) {
    for (final look in looks) {
      testWidgets('$name ${look.name}', (tester) async {
        final app = channelsApp(isAndroid: !look.name.startsWith('glass'));
        if (name.startsWith('telegram')) {
          app.thisPhone.channels.settings['telegram'] = {
            'owners': ['5521000'],
            'allow_from': ['5521000', '8812345'],
            'groups': {
              '-1002233': {
                'enabled': true,
                'allow_from': ['8812345'],
              },
            },
          };
        }
        await app.pump(tester, at: at, look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('channels/$name ${look.name}');
      });
    }
  }

  for (final look in _small) {
    testWidgets('faults ${look.name}', (tester) async {
      for (final (id, name, fault, details) in [
        ('telegram', 'Telegram', ChannelFault.agentMissing, ['gone']),
        ('slack', 'Slack', ChannelFault.scopesMissing, ['chat:write']),
        ('discord', 'Discord', ChannelFault.messageContentIntent, <String>[]),
      ]) {
        final app = channelsApp();
        app.thisPhone.channels.put(
          ChannelView(
            id: id,
            name: name,
            isConfigured: true,
            isEnabled: true,
            // Discord goes on, without the texts in groups.
            state: id == 'discord' ? 'connected' : 'needs_attention',
            fault: fault,
            faultDetails: details,
          ),
        );
        await app.pump(tester, at: channelPlace(id), look: look, picture: true);
        expect(tester.takeException(), isNull);
        await tester.shoot('channels/fault ${fault.name} ${look.name}');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('slack guide ${look.name}', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels.all.value = [];
      app.thisPhone.channels.all.value = [
        const ChannelView(
          id: 'slack',
          name: 'Slack',
          isConfigured: false,
          isEnabled: false,
          state: 'off',
        ),
      ];
      await app.pump(tester, at: channelPlace('slack'), look: look);
      expect(tester.takeException(), isNull);
      await tester.shoot('channels/slack guide ${look.name}');
    });
  }

  for (final (name, look) in [
    for (final look in _small) (look.name, look),
    (
      'huge text',
      const FcLook(
        DesignLanguage.glass,
        size: Size(320, 1400),
        textScale: 3.1,
        padding: EdgeInsets.only(top: 20),
      ),
    ),
    (
      'right to left',
      const FcLook(
        DesignLanguage.material,
        size: Size(412, 915),
        direction: TextDirection.rtl,
        padding: EdgeInsets.only(top: 48, bottom: 24),
      ),
    ),
  ]) {
    testWidgets('first message and people, $name', (tester) async {
      final app = channelsApp();
      app.thisPhone.channels.requests.value = const [];
      await app.pump(
        tester,
        at: channelPlace('telegram'),
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('channels/first $name');
      await tester.pumpWidget(const SizedBox());
      final settled = channelsApp();
      settled.thisPhone.channels.requests.value = const [];
      settled.thisPhone.channels.settings['telegram'] = {
        'owners': ['5521000'],
        'allow_from': ['5521000', '8812345'],
        'groups': {
          '-1002233': {'require_mention': false},
        },
      };
      final telegram = settled.thisPhone.channels.all.value.firstWhere(
        (channel) => channel.id == 'telegram',
      );
      settled.thisPhone.channels.put(
        ChannelView(
          id: telegram.id,
          name: telegram.name,
          isConfigured: true,
          isEnabled: true,
          state: telegram.state,
          accountName: telegram.accountName,
          names: const {'8812345': 'Ben', '-1002233': 'Climbing on Sunday'},
        ),
      );
      await settled.pump(
        tester,
        at: channelPlace('telegram'),
        look: look,
        picture: true,
      );
      await tester.scrollUntilVisible(
        find.text(words.channelsGroups),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('channels/people $name');
    });

    testWidgets('telegram guide and a refusal, $name', (tester) async {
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
        look: look,
        picture: true,
      );
      expect(tester.takeException(), isNull);
      await tester.shoot('channels/telegram guide $name');
      final field = find.byType(EditableText);
      await tester.scrollUntilVisible(
        field,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(field, '${'1' * 9}:${'A' * 35}');
      await tester.pumpAndSettle();
      app.thisPhone.nextTrouble = const Trouble(
        TroubleKind.rejected,
        reason: 'webhookSet',
      );
      await tester.tap(find.text(words.channelsConnect).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('channels/telegram refused $name');
    });
  }
}
