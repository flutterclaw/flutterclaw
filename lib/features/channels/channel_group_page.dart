import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/parts/who_is_you.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_desk.dart';
import 'add_member.dart';
import 'answering_agent.dart';
import 'channel_access.dart';
import 'channel_logic.dart';
import 'member_ids.dart';

/// One group of a messenger: whether an agent answers there, which one, when and
/// whom.
class ChannelGroupPage extends ConsumerWidget {
  const ChannelGroupPage({
    required this.channelId,
    required this.groupId,
    super.key,
  });

  final String channelId;
  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final channel = ref
        .watch(thisPhoneProvider)
        .channels
        .all
        .watch(context)
        .where((channel) => channel.id == channelId && channel.isConfigured)
        .firstOrNull;
    return PhoneGate(
      title: words.channelsGroups,
      child: channel == null
          ? FcPage(
              title: words.channelsGroups,
              grouped: true,
              slivers: [_gone(words)],
            )
          : _Group(channel, groupId, key: ValueKey((channelId, groupId))),
    );
  }
}

Widget _gone(Words words) => SliverFillRemaining(
  hasScrollBody: false,
  child: Center(
    child: FcEmpty(icon: FcIcon.message, title: words.channelsGroupGone),
  ),
);

class _Group extends ConsumerStatefulWidget {
  const _Group(this.channel, this.id, {super.key});

  final ChannelView channel;
  final String id;

  @override
  ConsumerState<_Group> createState() => _GroupState();
}

class _GroupState extends ConsumerState<_Group> with AccessDesk {
  /// Who was on the list before everybody could write, for a change of mind.
  Object? _listBefore;

  /// What the page shows while the group is being removed, and as it leaves.
  Map<String, Object?>? _removed;

  @override
  ChannelView get channel => widget.channel;

  void _set(String rule, Object? value) =>
      unawaited(change((now) => now.withRule(widget.id, rule, value)));

  static List<String> _peopleOf(Map<String, Object?>? rules) => [
    if (rules?['allow_from'] case final List<Object?> people)
      for (final id in people) '$id',
  ];

  static List<String> _peopleIn(Access now, String group) =>
      _peopleOf(now.groups[group]);

  Future<void> _chooseAgent(Object? usual) async {
    final picked = await pickAnsweringAgent(context);
    if (picked == null || !mounted) return;
    _set('agent', picked == (usual ?? usualAgentId(ref)) ? null : picked);
  }

  Future<void> _addPerson(Access access) async {
    final id = await showAddMember(
      context,
      messenger: channel.id,
      member: Member.person,
      title: context.words.channelsAddPerson,
      known: [...access.owners, ..._peopleIn(access, widget.id)],
    );
    if (id == null || !mounted) return;
    await change(
      (now) => now.withRule(widget.id, 'allow_from', [
        ..._peopleIn(now, widget.id),
        id,
      ]),
    );
  }

  Future<void> _remove(Map<String, Object?> rules) async {
    final words = context.words;
    final sure = await showFcConfirm(
      context,
      title: words.channelsGroupRemoveTitle,
      message: words.channelsGroupRemoveText,
      confirm: words.appRemove,
      destructive: true,
    );
    if (!sure || !mounted || _removed != null) return;
    setState(() => _removed = rules);
    final isGone = await change((now) => now.withoutGroup(widget.id));
    if (!mounted) return;
    if (isGone) return context.leave();
    setState(() => _removed = null);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final name = words.channelName(channel.names[widget.id], widget.id);
    return FcPage(
      title: name ?? words.channelId(widget.id),
      grouped: true,
      slivers: [
        accessSliver((context, settings) {
          final access = Access(settings);
          final rules = access.groups[widget.id] ?? _removed;
          if (rules == null) return _gone(words);
          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: _answering(rules)),
              SliverToBoxAdapter(
                child: AnsweringAgent(
                  rules['agent'] ?? settings['agent'],
                  footer: rules['agent'] == null
                      ? words.channelsGroupSameAgent
                      : words.channelsGroupOwnAgent,
                  onTap: () => unawaited(_chooseAgent(settings['agent'])),
                ),
              ),
              SliverToBoxAdapter(child: _who(rules)),
              if (rules['allow_from'] is List<Object?>)
                SliverToBoxAdapter(child: _people(access, rules)),
              SliverToBoxAdapter(
                child: FcSection(
                  children: [
                    FcButtonRow(
                      label: words.channelsGroupRemove,
                      icon: FcIcon.delete,
                      destructive: true,
                      busy: _removed != null,
                      onPressed: () => unawaited(_remove(rules)),
                    ),
                  ],
                ),
              ),
            ],
          );
        }),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }

  Widget _answering(Map<String, Object?> rules) {
    final words = context.words;
    final needsMention = rules['require_mention'] != false;
    return FcSection(
      footer: channel.id == 'telegram' && !needsMention
          ? words.channelsTelegramPrivacy.withWholeCommands
          : null,
      children: [
        FcSwitchRow(
          title: words.channelsGroupAnswer,
          value: rules['enabled'] == true,
          onChanged: (value) => _set('enabled', value),
        ),
        FcSwitchRow(
          title: words.channelsGroupMention,
          subtitle: words.channelsGroupMentionText,
          value: needsMention,
          onChanged: (value) => _set('require_mention', value),
        ),
      ],
    );
  }

  Widget _who(Map<String, Object?> rules) {
    final words = context.words;
    final list = rules['allow_from'];
    return FcSection(
      header: words.channelsWho,
      children: [
        FcCheckRow.single(
          title: words.channelsGroupEverybody,
          selected: list == null,
          onTap: () {
            // A second tap must not forget it.
            if (list == null) return;
            _listBefore = list;
            _set('allow_from', null);
          },
        ),
        FcCheckRow.single(
          title: words.channelsGroupList,
          subtitle: words.channelsGroupListText,
          selected: list != null,
          onTap: () {
            if (list == null) {
              _set('allow_from', _listBefore ?? const <String>[]);
            }
          },
        ),
      ],
    );
  }

  Widget _people(Access access, Map<String, Object?> rules) {
    final words = context.words;
    final people = _peopleOf(rules);
    return FcSection(
      header: words.channelsPeople,
      footer: people.isEmpty ? words.channelsGroupNobody : null,
      children: [
        for (final id in people)
          PersonRow(
            key: ValueKey(id),
            channel: channel,
            id: id,
            actions: [
              FcAction(
                label: words.appRemove,
                icon: FcIcon.delete,
                destructive: true,
                onSelected: () => unawaited(
                  change(
                    (now) => now.withRule(widget.id, 'allow_from', [
                      for (final other in _peopleIn(now, widget.id))
                        if (other != id) other,
                    ]),
                  ),
                ),
              ),
            ],
          ),
        FcButtonRow(
          label: words.channelsAddPerson,
          icon: FcIcon.add,
          onPressed: () => unawaited(_addPerson(access)),
        ),
      ],
    );
  }
}
