import 'package:fc_design/fc_design.dart' show DesignLanguage;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'channels_world.dart';

const _small = [
  AppLooks.glass,
  AppLooks.materialDark,
  AppLooks.materialLargeText,
];

/// The usual ones, and two that few people have.
final _strange = [
  for (final look in _small) (look, look.name),
  (
    const FcLook(
      DesignLanguage.glass,
      size: Size(320, 1400),
      textScale: 3.1,
      padding: EdgeInsets.only(top: 20),
    ),
    'huge text',
  ),
  (
    const FcLook(
      DesignLanguage.material,
      size: Size(412, 915),
      direction: TextDirection.rtl,
      padding: EdgeInsets.only(top: 48, bottom: 24),
    ),
    'right to left',
  ),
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

  for (final (look, name) in _strange) {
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
      final open = find.text(words.channelsFirstOpen('Telegram'));
      // In the middle, where no bar lies above it.
      await Scrollable.ensureVisible(tester.element(open), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.shoot('channels/first link $name');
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

  for (final (look, called) in _strange) {
    testWidgets('linking WhatsApp $called', (tester) async {
      for (final (name, step) in [
        ('asking', null),
        ('code', const ShowLinkCode('ABCD1234')),
        ('scan', ShowLinkQr('2@${'abc' * 60}', DateTime.utc(2026))),
        ('confirming', const LinkConfirming()),
        ('expired', null),
      ]) {
        final app = channelsApp();
        await app.pump(
          tester,
          at: channelPlace('whatsapp'),
          look: look,
          picture: true,
        );
        final button = name == 'scan'
            ? find.text(words.channelsWhatsappUseQr)
            : find.text(words.channelsWhatsappGetCode);
        await tester.scrollUntilVisible(
          find.byType(EditableText),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(find.byType(EditableText), '+34600000000');
        await tester.pumpAndSettle();
        // In the middle, as the bar covers the top.
        await Scrollable.ensureVisible(
          tester.element(button.last),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(button.last);
        await tester.pump();
        final linking = app.thisPhone.channels.linking!;
        if (step != null) linking.add(step);
        if (name == 'expired') {
          linking.addError(
            const Trouble(TroubleKind.rejected, reason: 'linkExpired'),
          );
        }
        // The wheel turns until WhatsApp answers.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        await tester.shoot('channels/whatsapp $name $called');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('linked to WhatsApp $called', (tester) async {
      for (final mode in ['self', 'number', 'blocked']) {
        final app = channelsApp();
        app.thisPhone.channels
          ..settings['whatsapp'] = {
            'account': '34600000000',
            'mode': mode == 'self' ? 'self' : 'number',
            'owners': ['self', '34600000000@s.whatsapp.net'],
            'dm_policy': mode == 'self' ? 'allowlist' : 'ask',
            'allow_from': ['34611111111@s.whatsapp.net'],
          }
          ..put(
            ChannelView(
              id: 'whatsapp',
              name: 'WhatsApp',
              isConfigured: true,
              isEnabled: true,
              state: mode == 'blocked' ? 'needs_attention' : 'connected',
              fault: mode == 'blocked' ? ChannelFault.accountBlocked : null,
              accountName: '+34600000000',
              names: const {'34611111111@s.whatsapp.net': 'Ben'},
            ),
          );
        await app.pump(
          tester,
          at: channelPlace('whatsapp'),
          look: look,
          picture: true,
        );
        expect(tester.takeException(), isNull);
        await tester.shoot('channels/whatsapp $mode $called');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
