import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/needs_you.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/need_card.dart';
import '../../app/parts/owner.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_logic.dart';
import 'channel_refusal.dart';
import 'channel_words.dart';

/// Whom one writes to there, and how it is doing.
class ChannelHeader extends StatelessWidget {
  const ChannelHeader({
    required this.channel,
    required this.headKey,
    required this.nameKey,
    super.key,
  });

  final ChannelView channel;

  /// See `NameInBar`.
  final Key headKey;
  final Key nameKey;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final last = channel.lastActivityAt;
    return PageHead(
      key: headKey,
      nameKey: nameKey,
      art: Mark.channel(channel.id, name: channel.name, size: PageHead.artSize),
      title: switch (channel.accountName) {
        // Who one writes to.
        final account? => words.revealed(account),
        null => channel.name,
      },
      subtitle: last == null
          ? null
          : words.channelsLast(When.of(context).full(last)),
      state: words.channelState(channel),
      tone: channelTone(channel),
    );
  }
}

/// A card as wide as a form.
class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.actions,
    this.text,
    this.tone = FcTone.neutral,
  });

  final String title;
  final String? text;
  final FcTone tone;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Inset(
    top: FcSpace.x4,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        child: FcCard(
          tone: tone,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: WholeWords(title, style: context.type.headline),
              ),
              if (text case final text?) ...[
                const SizedBox(height: FcSpace.x1),
                WholeWords(text, style: context.type.callout),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: FcSpace.x3),
                Wrap(
                  spacing: FcSpace.x2,
                  runSpacing: FcSpace.x2,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// What is wrong, and what can be done.
class ChannelAttention extends ConsumerWidget {
  const ChannelAttention({
    required this.channel,
    required this.isBusy,
    required this.onRetry,
    required this.onChange,
    required this.onChooseAgent,
    super.key,
  });

  final ChannelView channel;
  final bool isBusy;
  final VoidCallback onRetry;
  final VoidCallback onChange;
  final VoidCallback onChooseAgent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final fault = channel.fault ?? ChannelFault.other;
    final remedy = remedyFor(fault, isLinked: isLinked(channel));
    final page = faultPage(channel.id, fault, channel.faultDetails);
    FcButtonKind kindOf(ChannelRemedy other) =>
        remedy == other ? FcButtonKind.primary : FcButtonKind.plain;
    final retry = FcButton(
      label: words.appTryAgain,
      kind: kindOf(ChannelRemedy.retry),
      busy: isBusy,
      onPressed: onRetry,
    );
    final change = FcButton(
      label: isLinked(channel) ? words.channelsLinkAgain : words.channelsChange,
      kind: remedy == ChannelRemedy.link
          ? FcButtonKind.primary
          : kindOf(ChannelRemedy.change),
      onPressed: onChange,
    );
    return _Card(
      title: words.channelsBroken(channel.name),
      text: words.channelAttention(channel),
      tone: FcTone.danger,
      actions: switch (remedy) {
        ChannelRemedy.chooseAgent => [
          FcButton(label: words.channelsNoAgent, onPressed: onChooseAgent),
        ],
        ChannelRemedy.change => [change, retry],
        ChannelRemedy.link => [
          change,
          // The other program may have ended meanwhile.
          if (fault == ChannelFault.usedElsewhere) retry,
        ],
        ChannelRemedy.retry => [retry, change],
        ChannelRemedy.openPage => [
          if (page != null)
            FcButton(
              label: words.channelsOpenPage(channel.name),
              onPressed: () => unawaited(
                attempt(context, () async {
                  await ref.read(outsideProvider).open(page);
                }),
              ),
            ),
          retry,
          change,
        ],
      },
    );
  }
}

/// Right after connecting: how the user shows the phone who they are.
class ChannelFirstMessage extends ConsumerStatefulWidget {
  const ChannelFirstMessage({required this.channel, this.ownNumber, super.key});

  final ChannelView channel;

  /// The digits of the user's own number, when that is what was linked. They
  /// write to themselves then.
  final String? ownNumber;

  @override
  ConsumerState<ChannelFirstMessage> createState() =>
      _ChannelFirstMessageState();
}

class _ChannelFirstMessageState extends ConsumerState<ChannelFirstMessage>
    with Acting {
  /// Opens the bot with a link that shows it who the user is. The link lets in
  /// whoever has it, so it is only made once the user has agreed to that, as
  /// with “This is me”.
  Future<void> _openAsOwner() async {
    final words = context.words;
    final channel = widget.channel;
    final isSure = await showFcConfirm(
      context,
      title: words.channelsFirstLinkTitle(channel.name),
      message: words.channelsFirstLinkText(
        channel.name,
        OwnerLink.lasts.inMinutes,
      ),
      confirm: words.channelsFirstOpen(channel.name),
    );
    if (!isSure ||
        !mounted ||
        !await isOwner(context, ref, reason: words.appOwnerAccess) ||
        !mounted) {
      return;
    }
    final channels = ref.read(thisPhoneProvider).channels;
    final outside = ref.read(outsideProvider);
    await act(() async {
      final code = await channels.ownerCode(channel.id);
      await outside.open(botChat(channel, code: code)!);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final ChannelFirstMessage(:channel, :ownNumber) = widget;
    final bot = botChat(channel);
    final chat = ownNumber == null ? bot : Uri.https('wa.me', '/$ownNumber');
    return _Card(
      title: ownNumber == null ? words.channelsFirst : words.channelsFirstSelf,
      text: switch (channel.id) {
        _ when ownNumber != null => words.channelsFirstSelfText,
        _ when bot != null => words.channelsFirstTelegram,
        'discord' => words.channelsFirstDiscord,
        'slack' => words.channelsFirstSlack,
        'signal' => words.channelsFirstSignal,
        'whatsapp' => words.channelsFirstWhatsapp,
        _ => words.channelsFirstText(channel.name),
      },
      actions: [
        if (chat != null)
          FcButton(
            label: ownNumber == null
                ? words.channelsFirstOpen(channel.name)
                : words.channelsFirstSelfOpen,
            busy: isBusy(),
            onPressed: () => unawaited(
              ownNumber == null
                  ? _openAsOwner()
                  : act(() => ref.read(outsideProvider).open(chat)),
            ),
          ),
      ],
    );
  }
}

/// Somebody who waits, as in the inbox, with the answer that only belongs here:
/// that it is the user themselves.
class ChannelRequest extends StatelessWidget {
  const ChannelRequest({
    required this.request,
    required this.isBusy,
    required this.onMe,
    super.key,
  });

  final SenderRequest request;
  final bool isBusy;

  /// Null where it cannot be the user.
  final VoidCallback? onMe;

  @override
  Widget build(BuildContext context) => Inset(
    top: FcSpace.x4,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NeedCard(SenderNeed(request)),
            if (!request.isGroup && onMe != null)
              FcButton(
                label: context.words.channelsMe,
                kind: FcButtonKind.plain,
                busy: isBusy,
                onPressed: onMe,
              ),
          ],
        ),
      ),
    ),
  );
}
