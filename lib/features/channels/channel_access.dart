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
import 'person_row.dart';
import 'pick_group.dart';
import 'who_may_write.dart';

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
    final isOwn = isLinked(channel) && isOwnNumber(settings);
    return FcSliverGroup(
      slivers: [
        if (isLinked(channel))
          SliverToBoxAdapter(
            child: FcSection(
              header: words.channelsWhatsappWhose,
              children: whoseNumber(
                words,
                isOwn: isOwn,
                // As after linking: others may ask to write to a number of the
                // agent. To that of the user everybody writes who knows them.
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
        SliverToBoxAdapter(
          child: WhoMayWrite(
            access: access,
            isOwnNumber: isOwn,
            onChange: onChange,
          ),
        ),
        ..._who(context, ref, access, isOwn: isOwn),
        SliverToBoxAdapter(
          child: ChannelOptions(
            settings: settings,
            fields: [
              for (final field in fields)
                if (switch (field.key) {
                  'sign_answers' => isOwn,
                  'read_receipts' => !isOwn || access.hasOthers,
                  _ => true,
                })
                  field,
            ],
            onChange: onChange,
          ),
        ),
      ],
    );
  }

  /// The people and groups that may write. With their own number the user alone is
  /// the owner, in the chat with themselves, so there is nobody to add as one.
  List<Widget> _who(
    BuildContext context,
    WidgetRef ref,
    Access access, {
    required bool isOwn,
  }) {
    final words = context.words;
    final owners = [
      for (final id in access.owners)
        if (!isLinkedAccount(settings, id)) id,
    ];
    final people = [
      for (final id in access.people)
        if (!isOwn || !isLinkedAccount(settings, id)) id,
    ];
    return [
      if (!isOwn)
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
        footer: isOwn ? words.channelsPeopleOwn : words.channelsPeopleText,
        itemCount: people.length + 1,
        itemBuilder: (context, index) => index < people.length
            ? _person(
                context,
                access,
                people[index],
                isOwner: false,
                canBeMe: !isOwn,
              )
            : FcButtonRow(
                label: words.channelsAddPerson,
                icon: FcIcon.add,
                onPressed: () => unawaited(_addPerson(context, ref, access)),
              ),
      ),
      SliverToBoxAdapter(
        child: FcSection(
          header: words.channelsGroups,
          footer: _groupsText(words, access, isOwn: isOwn),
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
    final title = context.words.channelsAddGroup;
    final known = access.groups.keys;
    final id = channel.listsGroups
        ? await showPickGroup(
            context,
            channel: channel,
            title: title,
            known: known,
          )
        : await showAddMember(
            context,
            messenger: channel.id,
            member: Member.group,
            title: title,
            known: known,
          );
    if (id == null) return;
    // The same as after the owner has allowed it in the inbox.
    onChange(
      (now) => now.withGroup(id, {'enabled': true, 'require_mention': true}),
    );
  }

  /// Telegram itself keeps messages without a mention from a bot at first.
  String? _groupsText(Words words, Access access, {required bool isOwn}) {
    final texts = [
      if (access.groups.isNotEmpty &&
          access.groups.values.every((rules) => rules['allow_from'] == null))
        words.channelsGroupsText,
      if (isOwn) words.channelsGroupsOwn,
      if (channel.id == 'telegram' &&
          access.groups.values.any(
            (rules) => rules['require_mention'] == false,
          ))
        words.channelsTelegramPrivacy,
    ];
    return texts.isEmpty ? null : texts.join('\n');
  }

  Widget _person(
    BuildContext context,
    Access access,
    String id, {
    required bool isOwner,
    bool canBeMe = true,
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
        if (!isOwner && canBeMe)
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
