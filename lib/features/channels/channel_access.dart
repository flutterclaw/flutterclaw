import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_core/fc_core.dart' show revealed;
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
                        onChange((_) => {field.key: value ? 'yes' : null}),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  /// Telegram itself keeps messages without a mention from a bot at first.
  String _groupsText(Words words, Access access) => [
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
    return _Row(
      key: ValueKey(id),
      icon: FcIcon.profile,
      title: revealed(id),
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

  Widget _group(BuildContext context, String id, Map<String, Object?> rules) {
    final words = context.words;
    final needsMention = rules['require_mention'] != false;
    return _Row(
      key: ValueKey(id),
      icon: FcIcon.message,
      title: revealed(id),
      subtitle: needsMention
          ? words.channelsOnlyMentioned
          : words.channelsEveryMessage,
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
    required this.actions,
    this.subtitle,
    super.key,
  });

  final FcIcon icon;
  final String title;
  final String? subtitle;
  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) => FcSwipe(
    trailing: [actions.last],
    child: FcRow(
      icon: icon,
      // An id such as -100 stays in its order where text runs from the right.
      title: '\u2068\u200e$title\u2069',
      subtitle: subtitle,
      menu: actions,
      trailing: FcIconButton(
        icon: FcIcon.more,
        label: context.words.channelsMoreOf(title),
        menu: actions,
        onPressed: null,
      ),
    ),
  );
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
          onTap: () async {
            final picked = await showAgentSheet(
              context,
              title: words.channelsAnswers,
              where: (machine) => machine.kind == MachineKind.phone,
            );
            if (picked == null) return;
            final isUsual = agents.firstOrNull?.id == picked.id;
            onChange((_) => {'agent': isUsual ? null : picked.id});
          },
        ),
      ],
    );
  }
}
