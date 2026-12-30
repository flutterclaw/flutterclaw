import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/name_in_bar.dart';
import '../../app/parts/who_is_you.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_desk.dart';
import 'background_note.dart';
import 'channel_access.dart';
import 'channel_logic.dart';
import 'channel_refusal.dart';
import 'channel_status.dart';

/// A connected messenger: how it is doing, who may write and who answers.
class ChannelHome extends ConsumerStatefulWidget {
  const ChannelHome({
    required this.channel,
    required this.onChange,
    required this.onRemoved,
    this.invite,
    this.isNew = false,
    super.key,
  });

  final ChannelView channel;
  final VoidCallback onChange;
  final VoidCallback onRemoved;

  /// Adds a Discord bot to a server, right after it was connected.
  final Uri? invite;

  /// It was connected a moment ago. What it needs of the phone comes first then.
  final bool isNew;

  @override
  ConsumerState<ChannelHome> createState() => _ChannelHomeState();
}

class _ChannelHomeState extends ConsumerState<ChannelHome>
    with Acting, AccessDesk, NameInBar {
  @override
  ChannelView get channel => widget.channel;

  Future<void> _takeAway(
    String id,
    AccessChange remove,
    AccessChange undo,
  ) async {
    final words = context.words;
    if (!await change(remove) || !mounted) return;
    showFcNotice(
      context,
      words.channelsRemoved(words.channelPerson(channel.names[id], id)),
      icon: FcIcon.done,
      action: words.appUndo,
      onAction: () => unawaited(change(undo)),
    );
  }

  bool get _isLinked => isLinked(channel);

  Future<void> _retry() => act(
    () => channels.setEnabled(channel.id, enabled: true),
    key: 'retry',
    say: _say,
  );

  String _say(Trouble trouble) =>
      context.words.channelTrouble(trouble, channel);

  Future<void> _remove() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: _isLinked
          ? words.channelsUnlinkTitle
          : words.channelsRemoveTitle(channel.name),
      message: _isLinked ? words.channelsUnlinkText : words.channelsRemoveText,
      confirm: _isLinked ? words.channelsUnlinkNow : words.appRemove,
      destructive: true,
    );
    if (!sure || !mounted) return;
    final onRemoved = widget.onRemoved;
    await act(() async {
      await channels.remove(channel.id);
      onRemoved();
    }, key: 'remove');
  }

  /// Makes the sender of [request] an owner.
  Future<void> _thisIsMe(SenderRequest request) async {
    if (!await confirmIsMe(
          context,
          ref,
          messenger: channel.name,
          name: request.senderName,
          id: request.senderId,
          request: request,
        ) ||
        !mounted) {
      return;
    }
    await act(() async {
      await channels.decide(request.id, allow: true, isOwner: true);
    }, key: 'me');
  }

  Future<void> _makeOwner(String id) async {
    final isSure = await confirmIsMe(
      context,
      ref,
      messenger: channel.name,
      name: channel.names[id],
      id: id,
    );
    if (isSure && mounted) await change((now) => now.withOwner(id));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final requests = [
      for (final request
          in ref.watch(thisPhoneProvider).channels.requests.watch(context))
        if (request.channel == channel.id) request,
    ];
    final invite = widget.invite;
    return FcPage(
      // Below the account, which the page begins with, it says the messenger.
      title: channel.accountName == null ? inBar(channel.name) : channel.name,
      grouped: true,
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: ChannelHeader(
            channel: channel,
            headKey: headKey,
            nameKey: nameKey,
          ),
        ),
        if (channel.needsOwner)
          SliverToBoxAdapter(
            child: ChannelAttention(
              channel: channel,
              isBusy: isBusy('retry'),
              onRetry: () => unawaited(_retry()),
              onChange: widget.onChange,
              onChooseAgent: () => unawaited(
                chooseWhoAnswers(context, ref, (it) => unawaited(change(it))),
              ),
            ),
          ),
        if (widget.isNew)
          SliverToBoxAdapter(child: BackgroundNote(channelId: channel.id)),
        if (invite != null)
          SliverToBoxAdapter(
            child: FcSection(
              footer: words.channelsDiscordInviteText,
              children: [
                FcButtonRow(
                  label: words.channelsAddToServer,
                  icon: FcIcon.add,
                  onPressed: () => unawaited(
                    attempt(context, () async {
                      await ref.read(outsideProvider).open(invite);
                    }),
                  ),
                ),
              ],
            ),
          ),
        // One question at a time.
        if (channel.unclaimed.isNotEmpty &&
            !requests.any((request) => request.mayBeOwner))
          SliverToBoxAdapter(child: FcSection(children: [WhoIsYou(channel)])),
        accessSliver(
          (context, settings) => FcSliverGroup(
            slivers: [
              for (final request in requests)
                SliverToBoxAdapter(
                  child: ChannelRequest(
                    key: ValueKey(request.id),
                    request: request,
                    isBusy: isBusy('me'),
                    // Nobody else writes with the number of the user, and the
                    // card itself asks while nobody has said who it is.
                    onMe:
                        request.mayBeOwner || _isLinked && isOwnNumber(settings)
                        ? null
                        : () => unawaited(_thisIsMe(request)),
                  ),
                ),
              if (requests.isEmpty &&
                  channel.isEnabled &&
                  channel.state == 'connected' &&
                  (_isLinked && isOwnNumber(settings)
                      ? widget.isNew
                      : Access(settings).isWaitingForUser))
                SliverToBoxAdapter(
                  child: ChannelFirstMessage(
                    channel: channel,
                    ownNumber: _isLinked && isOwnNumber(settings)
                        ? '${settings['account'] ?? ''}'
                        : null,
                  ),
                ),
              SliverToBoxAdapter(child: _onOff(context)),
              ChannelAccess(
                channel: channel,
                settings: settings,
                fields: channels.fieldsOf(channel.id),
                onChange: (it) => unawaited(change(it)),
                onRemove: (id, remove, undo) =>
                    unawaited(_takeAway(id, remove, undo)),
                onMe: (id) => unawaited(_makeOwner(id)),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: _isLinked
                    ? words.channelsLinkAgain
                    : words.channelsChange,
                icon: _isLinked ? FcIcon.link : FcIcon.key,
                onPressed: widget.onChange,
              ),
              FcButtonRow(
                label: _isLinked
                    ? words.channelsUnlink
                    : words.channelsRemove(channel.name),
                icon: FcIcon.delete,
                destructive: true,
                busy: isBusy('remove'),
                onPressed: () => unawaited(_remove()),
              ),
            ],
          ),
        ),
        if (!widget.isNew)
          SliverToBoxAdapter(child: BackgroundNote(channelId: channel.id)),
        SliverPadding(
          padding: EdgeInsets.only(bottom: FcWidth.of(context).margin),
        ),
      ],
    );
  }

  Widget _onOff(BuildContext context) => FcSection(
    children: [
      FcSwitchRow(
        title: context.words.channelsAnswer,
        value: channel.isEnabled,
        busy: isBusy('on'),
        onChanged: (value) => unawaited(
          act(
            () => channels.setEnabled(channel.id, enabled: value),
            key: 'on',
            say: _say,
          ),
        ),
      ),
    ],
  );
}
