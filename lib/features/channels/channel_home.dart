import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/draft.dart';
import '../../app/parts/loaded.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'background_note.dart';
import 'channel_access.dart';
import 'channel_logic.dart';
import 'channel_refusal.dart';
import 'channel_status.dart';
import 'channel_words.dart';

/// A connected messenger: how it is doing, who may write and who answers.
class ChannelHome extends ConsumerStatefulWidget {
  const ChannelHome({
    required this.channel,
    required this.onChange,
    required this.onRemoved,
    this.invite,
    super.key,
  });

  final ChannelView channel;
  final VoidCallback onChange;
  final VoidCallback onRemoved;

  /// Adds a Discord bot to a server, right after it was connected.
  final Uri? invite;

  @override
  ConsumerState<ChannelHome> createState() => _ChannelHomeState();
}

class _ChannelHomeState extends ConsumerState<ChannelHome> with Acting {
  int _saved = 0;

  /// The settings after the last change, until they are read again.
  Map<String, Object?>? _latest;

  /// Everything the user has changed since it was saved last.
  late final Draft<List<AccessChange>> _draft = Draft(_save);

  Channels get _channels => ref.read(thisPhoneProvider).channels;
  ChannelView get _channel => widget.channel;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  static Map<String, Object?> _applied(
    Map<String, Object?> settings,
    List<AccessChange> changes,
  ) {
    var now = settings;
    for (final change in changes) {
      now = {...now, ...change(Access(now))};
    }
    return now;
  }

  /// Makes the changes from what is stored at that moment: meanwhile, somebody
  /// may have been let in elsewhere.
  Future<bool> _save(List<AccessChange> changes) => attempt(context, () async {
    final channels = _channels;
    final id = _channel.id;
    final before = await channels.settingsOf(id);
    final after = _applied(before, changes);
    await channels.save(id, settings: settingsPatch(before, after));
    final latest = await channels.settingsOf(id);
    if (!mounted) return;
    setState(() {
      _latest = latest;
      _saved++;
    });
  });

  Future<bool> _change(AccessChange change) =>
      _draft.want([...?_draft.value, change]);

  Future<Map<String, Object?>> _read() async {
    final settings = await _channels.settingsOf(_channel.id);
    _latest = null;
    return settings;
  }

  Future<void> _takeAway(
    String id,
    AccessChange remove,
    AccessChange undo,
  ) async {
    final words = context.words;
    if (!await _change(remove) || !mounted) return;
    showFcNotice(
      context,
      words.channelsRemoved(words.channelPerson(_channel.names[id], id)),
      icon: FcIcon.done,
      action: words.appUndo,
      onAction: () {
        if (mounted) unawaited(_change(undo));
      },
    );
  }

  Future<void> _retry() => act(
    () => _channels.setEnabled(_channel.id, enabled: true),
    key: 'retry',
    say: _say,
  );

  String _say(Trouble trouble) =>
      context.words.channelTrouble(trouble, _channel);

  Future<void> _remove() async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.channelsRemoveTitle(_channel.name),
      message: words.channelsRemoveText,
      confirm: words.appRemove,
      destructive: true,
    );
    if (!sure || !mounted) return;
    final onRemoved = widget.onRemoved;
    await act(() async {
      await _channels.remove(_channel.id);
      onRemoved();
    }, key: 'remove');
  }

  Future<bool> _isMe(String? name, String id) => showFcConfirm(
    context,
    title: context.words.channelsMeTitle,
    message: context.words.channelsMeText(
      context.words.channelPerson(name, id),
      _channel.name,
    ),
    confirm: context.words.channelsMe,
  );

  /// Makes the sender of [request] an owner.
  Future<void> _thisIsMe(SenderRequest request) async {
    if (!await _isMe(request.senderName, request.senderId) || !mounted) {
      return;
    }
    await act(() async {
      await _channels.decide(request.id, allow: true);
      await _change((now) => now.withOwner(request.senderId));
    }, key: 'me');
  }

  Future<void> _makeOwner(String id) async {
    if (!await _isMe(_channel.names[id], id) || !mounted) return;
    await _change((now) => now.withOwner(id));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final channel = _channel;
    final requests = [
      for (final request
          in ref.watch(thisPhoneProvider).channels.requests.watch(context))
        if (request.channel == channel.id) request,
    ];
    final invite = widget.invite;
    final isAttention = channel.isEnabled && channel.state == 'needs_attention';
    return FcPage(
      title: channel.name,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(child: ChannelHeader(channel: channel)),
        if (isAttention)
          SliverToBoxAdapter(
            child: ChannelAttention(
              channel: channel,
              isBusy: isBusy('retry'),
              onRetry: () => unawaited(_retry()),
              onChange: widget.onChange,
              onChooseAgent: () => unawaited(
                chooseWhoAnswers(
                  context,
                  ref,
                  (change) => unawaited(_change(change)),
                ),
              ),
            ),
          ),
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
        for (final request in requests)
          SliverToBoxAdapter(
            child: ChannelRequest(
              key: ValueKey(request.id),
              request: request,
              isBusy: isBusy('me'),
              onMe: () => unawaited(_thisIsMe(request)),
            ),
          ),
        Loaded<Map<String, Object?>>.sliver(
          about: (channel, _saved),
          load: _read,
          builder: (context, stored, _) => ValueListenableBuilder(
            valueListenable: _draft,
            builder: (context, changes, _) {
              final settings = _applied(_latest ?? stored, changes ?? const []);
              return SliverMainAxisGroup(
                slivers: [
                  if (requests.isEmpty &&
                      channel.isEnabled &&
                      channel.state == 'connected' &&
                      Access(settings).isWaitingForUser)
                    SliverToBoxAdapter(
                      child: ChannelFirstMessage(channel: channel),
                    ),
                  SliverToBoxAdapter(child: _onOff(context)),
                  ChannelAccess(
                    channel: channel,
                    settings: settings,
                    fields: _channels.fieldsOf(channel.id),
                    onChange: (change) => unawaited(_change(change)),
                    onRemove: (id, remove, undo) =>
                        unawaited(_takeAway(id, remove, undo)),
                    onMe: (id) => unawaited(_makeOwner(id)),
                  ),
                ],
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: words.channelsChange,
                icon: FcIcon.key,
                onPressed: widget.onChange,
              ),
              FcButtonRow(
                label: words.channelsRemove(channel.name),
                icon: FcIcon.delete,
                destructive: true,
                busy: isBusy('remove'),
                onPressed: () => unawaited(_remove()),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: BackgroundNote()),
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
        value: _channel.isEnabled,
        busy: isBusy('on'),
        onChanged: (value) => unawaited(
          act(
            () => _channels.setEnabled(_channel.id, enabled: value),
            key: 'on',
            say: _say,
          ),
        ),
      ),
    ],
  );
}
