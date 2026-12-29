import 'dart:async';

import 'package:fc_channels/fc_channels.dart' show slackAppManifest;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/guide_step.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_logic.dart';

/// The steps to connect [channelId], as slivers. Fields that no step names come
/// last, so that whatever a messenger asks for can be filled in. [aboutServer] is
/// what there is to say about the address in the first step.
List<Widget> guideSteps(
  BuildContext context,
  WidgetRef ref, {
  required String channelId,
  required List<ChannelField> fields,
  required Widget Function(ChannelField field) field,
  required Uri? invite,
  String? aboutServer,
}) {
  final words = context.words;
  final byKey = {for (final field in fields) field.key: field};
  final used = <String>{};
  List<Widget> rows(List<String> keys) => [
    for (final key in keys)
      if (byKey[key] case final found? when used.add(key)) field(found),
  ];
  Widget link(String title, String address, {FcIcon icon = FcIcon.link}) {
    final uri = Uri.parse(address);
    return FcRow(
      icon: icon,
      title: title,
      subtitle: uri.host,
      onTap: () => unawaited(
        attempt(context, () async {
          await ref.read(outsideProvider).open(uri);
        }),
      ),
    );
  }

  final steps = <(String, String?, List<Widget>)>[];
  switch (channelId) {
    case 'telegram':
      steps.addAll([
        (
          words.channelsTelegramCreate,
          words.channelsTelegramCreateText,
          [link(words.channelsOpenBotFather, 'https://t.me/BotFather')],
        ),
        (
          words.channelsTelegramPaste,
          words.channelsTelegramPasteText,
          rows(['token']),
        ),
      ]);
    case 'discord':
      steps.addAll([
        (
          words.channelsDiscordCreate,
          words.channelsDiscordCreateText,
          [
            link(
              words.channelsOpenDiscord,
              'https://discord.com/developers/applications',
            ),
          ],
        ),
        (words.channelsDiscordIntent, words.channelsDiscordIntentText, []),
        (
          words.channelsDiscordToken,
          words.channelsDiscordTokenText,
          [
            ...rows(['token']),
          ],
        ),
        (
          words.channelsDiscordInvite,
          invite == null
              ? words.channelsDiscordInviteLater
              : words.channelsDiscordInviteText,
          [
            if (invite != null)
              link(words.channelsAddToServer, '$invite', icon: FcIcon.add),
          ],
        ),
      ]);
    case 'slack':
      steps.addAll([
        (
          words.channelsSlackCreate,
          words.channelsSlackCreateText,
          [
            FcRow(
              icon: FcIcon.copy,
              title: words.channelsCopyManifest,
              onTap: () => unawaited(copyText(context, slackAppManifest)),
            ),
            link(words.channelsOpenSlack, 'https://api.slack.com/apps'),
          ],
        ),
        (
          words.channelsSlackInstall,
          words.channelsSlackInstallText,
          rows(['bot_token']),
        ),
        (
          words.channelsSlackSocket,
          words.channelsSlackSocketText,
          rows(['app_token']),
        ),
        (words.channelsSlackInvite, words.channelsSlackInviteText, []),
      ]);
    case 'signal':
      steps.addAll([
        (
          words.channelsSignalServer,
          words.channelsSignalServerText,
          [
            link(
              words.channelsSignalProject,
              'https://github.com/bbernhard/signal-cli-rest-api',
            ),
            ...rows(['url']),
          ],
        ),
        (
          words.channelsSignalNumber,
          words.channelsSignalNumberText,
          rows(['number']),
        ),
        (
          words.channelsSignalProxy,
          words.channelsSignalProxyText,
          rows(['login']),
        ),
      ]);
  }
  final switches = [
    for (final found in fields)
      if (found.isSwitch) found.key,
  ];
  final optional = rows(switches);
  final rest = rows([for (final found in fields) found.key]);
  return [
    for (final (index, (title, text, children)) in steps.indexed)
      SliverToBoxAdapter(
        child: GuideStep(
          number: guidedChannels.contains(channelId) ? index + 1 : null,
          title: title,
          text: text,
          footer: index == 0 ? aboutServer : null,
          children: children,
        ),
      ),
    if (rest.isNotEmpty)
      SliverToBoxAdapter(
        child: FcSection(
          header: steps.isEmpty ? null : words.channelsMore,
          children: rest,
        ),
      ),
    if (optional.isNotEmpty)
      SliverToBoxAdapter(
        child: FcSection(header: words.channelsOptions, children: optional),
      ),
  ];
}
