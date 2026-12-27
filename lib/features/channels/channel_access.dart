import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/parts/agent_sheet.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'channel_logic.dart';
import 'channel_words.dart';

/// What to change in the settings, made from who may write at that moment.
typedef AccessChange = Map<String, Object?> Function(Access now);

/// Who may write, who answers and how.
class ChannelAccess extends ConsumerWidget {
  const ChannelAccess({
    required this.channel,
    required this.settings,
    required this.fields,
    required this.onChange,
    required this.onRemove,
    required this.onMe,
    super.key,
  });

  final ChannelView channel;
  final Map<String, Object?> settings;
  final List<ChannelField> fields;
  final ValueChanged<AccessChange> onChange;

  /// Takes the right to write from somebody or from a group, and offers to give
  /// it back with the second change.
  final void Function(String id, AccessChange remove, AccessChange undo)
  onRemove;

  /// Makes somebody an owner after asking.
  final ValueChanged<String> onMe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final access = Access(settings);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _Answers(chosen: settings['agent'], onChange: onChange),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.channelsWho,
            footer: access.isClosed ? words.channelsNobody : null,
            children: [
              for (final (policy, title, text) in [
                ('ask', words.channelsPolicyAsk, words.channelsPolicyAskText),
                (
                  'allowlist',
                  words.channelsPolicyList,
                  words.channelsPolicyListText,
                ),
                ('off', words.channelsPolicyOff, words.channelsPolicyOffText),
              ])
                FcCheckRow.single(
                  title: title,
                  subtitle: text,
                  selected: access.policy == policy,
                  onTap: () => onChange((_) => {'dm_policy': policy}),
                ),
            ],
          ),
        ),
        if (access.owners.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.channelsOwners,
              footer: words.channelsOwnerHelp,
              children: [
                for (final id in access.owners)
                  _person(context, access, id, isOwner: true),
              ],
            ),
          ),
        if (access.people.isNotEmpty)
          FcSliverSection(
            header: words.channelsPeople,
            footer: words.channelsPeopleText,
            itemCount: access.people.length,
            itemBuilder: (context, index) =>
                _person(context, access, access.people[index], isOwner: false),
          ),
        if (access.groups.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.channelsGroups,
              footer: _groupsText(words, access),
              children: [
                for (final MapEntry(key: id, value: rules)
                    in access.groups.entries)
                  _group(context, id, rules),
              ],
            ),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.channelsOptions,
            children: [
              FcSwitchRow(
                title: words.channelsProgress,
                subtitle: words.channelsProgressText,
                value: settings['show_progress'] != false,
                onChanged: (value) => onChange((_) => {'show_progress': value}),
              ),
              for (final field in fields)
                if (field.key == 'link_previews')
                  FcSwitchRow(
                    title: words.channelsLinkPreviews,
                    subtitle: words.channelsLinkPreviewsText,
                    value: isOn(settings[field.key]),
                    onChanged: (value) =>
                        onChange((_) => {field.key: value ? true : null}),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  /// Telegram itself keeps messages without a mention from a bot at first.
  String _groupsText(Words words, Access access) => [
    if (access.groups.values.every((rules) => rules['allow_from'] == null))
      words.channelsGroupsText,
    if (channel.id == 'telegram' &&
        access.groups.values.any((rules) => rules['require_mention'] == false))
      words.channelsTelegramPrivacy,
  ].join('\n');

  Widget _person(
    BuildContext context,
    Access access,
    String id, {
    required bool isOwner,
  }) {
    final words = context.words;
    final isAllowed = access.allowFrom.contains(id);
    final remove = FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      section: 1,
      onSelected: () => onRemove(
        id,
        (now) => now.without(id),
        (now) => now.withPerson(id, isOwner: isOwner, isAllowed: isAllowed),
      ),
    );
    final name = _nameOf(words, id);
    return _Row(
      key: ValueKey(id),
      icon: FcIcon.profile,
      about: words.channelPerson(channel.names[id], id),
      title: name ?? _idOf(words, id),
      subtitle: name == null ? null : _idOf(words, id),
      actions: [
        if (!isOwner)
          FcAction(
            label: words.channelsMe,
            icon: FcIcon.key,
            onSelected: () => onMe(id),
          ),
        remove,
      ],
    );
  }

  /// What somebody calls themselves, or a group, as far as it is known. Each name
  /// keeps its own direction.
  String? _nameOf(Words words, String id) {
    final name = words.revealed(channel.names[id]?.trim() ?? '');
    return name.isEmpty || name == words.revealed(id)
        ? null
        : '\u2068$name\u2069';
  }

  /// An id such as -100 stays in its order where text runs from the right.
  String _idOf(Words words, String id) =>
      '\u2068\u200e${words.revealed(id)}\u2069';

  Widget _group(BuildContext context, String id, Map<String, Object?> rules) {
    final words = context.words;
    final needsMention = rules['require_mention'] != false;
    final name = _nameOf(words, id);
    return _Row(
      key: ValueKey(id),
      icon: FcIcon.message,
      about: words.channelPerson(channel.names[id], id),
      title: name ?? _idOf(words, id),
      subtitle: [
        if (name != null) _idOf(words, id),
        if (needsMention)
          words.channelsOnlyMentioned
        else
          words.channelsEveryMessage,
        if (rules['allow_from'] case final List<Object?> people)
          words.channelsGroupSome(people.length),
      ].join('\n'),
      actions: [
        FcAction(
          label: needsMention
              ? words.channelsAnswerAll
              : words.channelsAnswerMentioned,
          icon: FcIcon.message,
          onSelected: () =>
              onChange((now) => now.withMention(id, needed: !needsMention)),
        ),
        FcAction(
          label: words.appRemove,
          icon: FcIcon.delete,
          destructive: true,
          section: 1,
          onSelected: () => onRemove(
            id,
            (now) => now.withoutGroup(id),
            (now) => now.withGroup(id, rules),
          ),
        ),
      ],
    );
  }
}

/// Somebody or a group with what can be done, behind a button, a swipe and a
/// long press. The last action removes.
class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    required this.about,
    required this.actions,
    this.subtitle,
    super.key,
  });

  final FcIcon icon;
  final String title;

  /// Who it is, as a screen reader says it.
  final String about;
  final String? subtitle;
  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) => FcSwipe(
    trailing: [actions.last],
    child: FcRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      menu: actions,
      trailing: FcIconButton(
        icon: FcIcon.more,
        label: context.words.channelsMoreOf(about),
        menu: actions,
        onPressed: null,
      ),
    ),
  );
}

/// Asks for the agent that gets the messages and hands on the change.
Future<void> chooseWhoAnswers(
  BuildContext context,
  WidgetRef ref,
  ValueChanged<AccessChange> onChange,
) async {
  final agents = ref.read(thisPhoneProvider).agents.all;
  final picked = await showAgentSheet(
    context,
    title: context.words.channelsAnswers,
    where: (machine) => machine.kind == MachineKind.phone,
  );
  if (picked == null) return;
  final isUsual = agents.value.firstOrNull?.id == picked.id;
  onChange((_) => {'agent': isUsual ? null : picked.id});
}

/// The agent that gets the messages.
class _Answers extends ConsumerWidget {
  const _Answers({required this.chosen, required this.onChange});

  final Object? chosen;
  final ValueChanged<AccessChange> onChange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final agents = ref.watch(thisPhoneProvider).agents.all.watch(context);
    final agent =
        agents.where((agent) => agent.id == chosen).firstOrNull ??
        (chosen == null ? agents.firstOrNull : null);
    return FcSection(
      header: words.channelsAnswers,
      footer: words.channelsAnswersText,
      children: [
        FcRow(
          title: agent?.name ?? words.channelsNoAgent,
          leading: agent == null
              ? null
              : AgentOrb(
                  hue: hueOf(
                    context,
                    ref,
                    machineId: phoneMachineId(ref),
                    agentId: agent.id,
                  ),
                  size: FcSpace.x8,
                  emoji: agent.emoji.isEmpty ? null : agent.emoji,
                ),
          onTap: () => unawaited(chooseWhoAnswers(context, ref, onChange)),
        ),
      ],
    );
  }
}
