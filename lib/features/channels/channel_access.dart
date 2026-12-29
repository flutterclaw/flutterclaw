import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/owner.dart' as owner;
import '../../app/parts/who_is_you.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_desk.dart';
import 'add_member.dart';
import 'answering_agent.dart';
import 'channel_logic.dart';
import 'channel_options.dart';
import 'member_ids.dart';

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
    final owners = [
      for (final id in access.owners)
        if (!isLinkedAccount(settings, id)) id,
    ];
    // With the number of the user nobody else ever gets an answer.
    final isAlone = isLinked(channel) && isOwnNumber(settings);
    return FcSliverGroup(
      slivers: [
        if (isLinked(channel))
          SliverToBoxAdapter(
            child: FcSection(
              header: words.channelsWhatsappWhose,
              children: whoseNumber(
                words,
                isOwn: isAlone,
                // As after linking: others may ask to write to a number of the
                // agent, and never to that of the user.
                onChange: (isOwn) => onChange(
                  (_) => {
                    'mode': isOwn ? 'self' : 'number',
                    'dm_policy': isOwn ? 'allowlist' : 'ask',
                  },
                ),
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: AnsweringAgent(
            settings['agent'],
            footer: words.channelsAnswersText,
            onTap: () => unawaited(chooseWhoAnswers(context, ref, onChange)),
          ),
        ),
        if (!isAlone) ..._who(context, ref, access, owners),
        SliverToBoxAdapter(
          child: ChannelOptions(
            settings: settings,
            fields: [
              for (final field in fields)
                if (field.key != 'sign_answers' || isAlone)
                  if (field.key != 'read_receipts' || !isAlone) field.key,
            ],
            onChange: onChange,
          ),
        ),
      ],
    );
  }

  /// Everything about the people and groups that may write.
  List<Widget> _who(
    BuildContext context,
    WidgetRef ref,
    Access access,
    List<String> owners,
  ) {
    final words = context.words;
    return [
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
      SliverToBoxAdapter(
        child: FcSection(
          header: words.channelsOwners,
          footer: words.channelsOwnerHelp,
          children: [
            for (final id in owners)
              _person(context, access, id, isOwner: true),
            FcButtonRow(
              label: words.channelsAddOwner,
              icon: FcIcon.add,
              onPressed: () => unawaited(_addOwner(context, access)),
            ),
          ],
        ),
      ),
      FcSliverSection(
        header: words.channelsPeople,
        footer: words.channelsPeopleText,
        itemCount: access.people.length + 1,
        itemBuilder: (context, index) => index < access.people.length
            ? _person(context, access, access.people[index], isOwner: false)
            : FcButtonRow(
                label: words.channelsAddPerson,
                icon: FcIcon.add,
                onPressed: () => unawaited(_addPerson(context, ref, access)),
              ),
      ),
      SliverToBoxAdapter(
        child: FcSection(
          header: words.channelsGroups,
          footer: _groupsText(words, access),
          children: [
            for (final MapEntry(key: id, value: rules) in access.groups.entries)
              _group(context, id, rules),
            FcButtonRow(
              label: words.channelsAddGroup,
              icon: FcIcon.add,
              onPressed: () => unawaited(_addGroup(context, access)),
            ),
          ],
        ),
      ),
    ];
  }

  Future<void> _addOwner(BuildContext context, Access access) async {
    final id = await showAddMember(
      context,
      messenger: channel.id,
      member: Member.person,
      title: context.words.channelsAddOwner,
      known: access.owners,
    );
    if (id != null) onMe(id);
  }

  Future<void> _addPerson(
    BuildContext context,
    WidgetRef ref,
    Access access,
  ) async {
    final id = await showAddMember(
      context,
      messenger: channel.id,
      member: Member.person,
      title: context.words.channelsAddPerson,
      known: [...access.owners, ...access.people],
    );
    if (id == null || !context.mounted) return;
    final reason = context.words.appOwnerAccess;
    if (!await owner.isOwner(context, ref, reason: reason)) return;
    onChange((now) => now.withPerson(id, isOwner: false, isAllowed: true));
  }

  Future<void> _addGroup(BuildContext context, Access access) async {
    final id = await showAddMember(
      context,
      messenger: channel.id,
      member: Member.group,
      title: context.words.channelsAddGroup,
      known: access.groups.keys,
    );
    if (id == null) return;
    // The same as after the owner has allowed it in the inbox.
    onChange(
      (now) => now.withGroup(id, {'enabled': true, 'require_mention': true}),
    );
  }

  /// Telegram itself keeps messages without a mention from a bot at first.
  String _groupsText(Words words, Access access) => [
    if (access.groups.isNotEmpty &&
        access.groups.values.every((rules) => rules['allow_from'] == null))
      words.channelsGroupsText,
    words.channelsGroupsOther,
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
    return PersonRow(
      key: ValueKey(id),
      channel: channel,
      id: id,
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
    final name = words.channelName(channel.names[id], id);
    final remove = FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      onSelected: () => onRemove(
        id,
        (now) => now.withoutGroup(id),
        (now) => now.withGroup(id, rules),
      ),
    );
    return FcSwipe(
      key: ValueKey(id),
      trailing: [remove],
      child: FcRow(
        icon: FcIcon.message,
        title: name ?? words.channelId(id),
        subtitle: [
          if (name != null) words.channelId(id),
          if (rules['enabled'] != true)
            words.channelsOff
          else ...[
            if (rules['require_mention'] != false)
              words.channelsOnlyMentioned
            else
              words.channelsEveryMessage,
            if (rules['allow_from'] case final List<Object?> people)
              words.channelsGroupSome(people.length),
          ],
        ].join('\n'),
        menu: [remove],
        onTap: () => context.open(ChannelGroupSpot(channel.id, id)),
      ),
    );
  }
}

/// Asks for the agent that gets the messages and hands on the change.
Future<void> chooseWhoAnswers(
  BuildContext context,
  WidgetRef ref,
  ValueChanged<AccessChange> onChange,
) async {
  final picked = await pickAnsweringAgent(context);
  if (picked == null) return;
  onChange((_) => {'agent': picked == usualAgentId(ref) ? null : picked});
}

/// Somebody with what can be done, behind a button, a swipe and a long press.
/// The last action removes.
class PersonRow extends StatelessWidget {
  const PersonRow({
    required this.channel,
    required this.id,
    required this.actions,
    super.key,
  });

  final ChannelView channel;
  final String id;
  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final called = channel.names[id];
    final name = words.channelName(called, id);
    return FcSwipe(
      trailing: [actions.last],
      child: FcRow(
        icon: FcIcon.profile,
        title: name ?? words.channelId(id),
        subtitle: name == null ? null : words.channelId(id),
        menu: actions,
        trailing: FcIconButton(
          icon: FcIcon.more,
          quiet: true,
          label: words.channelsMoreOf(words.channelPerson(called, id)),
          menu: actions,
          onPressed: null,
        ),
      ),
    );
  }
}
