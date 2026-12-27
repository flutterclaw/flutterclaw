import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/needs_you.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/need_card.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_logic.dart';
import 'channel_refusal.dart';
import 'channel_words.dart';

/// Whom one writes to there, and how it is doing.
class ChannelHeader extends StatelessWidget {
  const ChannelHeader({required this.channel, super.key});

  final ChannelView channel;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    final type = context.type;
    final account = channel.accountName;
    final last = channel.lastActivityAt;
    return Inset(
      top: FcSpace.x4,
      child: MergeSemantics(
        child: Column(
          children: [
            Mark.channel(
              channel.id,
              name: channel.name,
              size: FcSpace.x12 + FcSpace.x6,
            ),
            const SizedBox(height: FcSpace.x3),
            // The bar above says the messenger; this says who one writes to.
            if (account != null) ...[
              Text(
                words.revealed(account),
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: type.title.copyWith(color: colors.text),
              ),
              const SizedBox(height: FcSpace.x1),
            ],
            FcStatus(
              tone: channelTone(channel),
              label: words.channelState(channel),
            ),
            if (last != null) ...[
              const SizedBox(height: FcSpace.x1),
              Text(
                words.channelsLast(When.of(context).full(last)),
                style: type.footnote.copyWith(color: colors.textSecondary),
              ),
            ],
          ],
        ),
      ),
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
                child: Text(title, style: context.type.headline),
              ),
              if (text case final text?) ...[
                const SizedBox(height: FcSpace.x1),
                Text(text, style: context.type.callout),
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
    final remedy = remedyFor(fault);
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
      label: words.channelsChange,
      kind: kindOf(ChannelRemedy.change),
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
class ChannelFirstMessage extends ConsumerWidget {
  const ChannelFirstMessage({required this.channel, super.key});

  final ChannelView channel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final chat = botChat(channel);
    return _Card(
      title: words.channelsFirst,
      text: switch (channel.id) {
        'discord' => words.channelsFirstDiscord,
        'slack' => words.channelsFirstSlack,
        'signal' => words.channelsFirstSignal,
        _ => words.channelsFirstText(channel.name),
      },
      actions: [
        if (chat != null)
          FcButton(
            label: words.channelsFirstOpen(channel.name),
            onPressed: () => unawaited(
              attempt(context, () async {
                await ref.read(outsideProvider).open(chat);
              }),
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
  final VoidCallback onMe;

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
            if (!request.isGroup)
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
