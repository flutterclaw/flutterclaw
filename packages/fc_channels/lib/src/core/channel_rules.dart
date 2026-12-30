import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../adapter/channel_event.dart';

/// What happens to a direct message, `dm_policy`.
enum DirectPolicy {
  /// The owner decides about each new sender.
  ask,

  /// Only listed senders are answered, others are ignored.
  allowlist,

  /// Everybody is answered. Who is not listed gets what a group gets.
  open,

  /// Nobody is answered.
  off,
}

/// The part of `channels.<id>` that says who may write to the agent.
///
/// It fails closed: a value of the wrong type or with an unknown meaning gives
/// the least access. It is therefore read from the configuration as written,
/// not from the effective values, where such a value would be replaced by its
/// default.
@immutable
final class ChannelRules {
  const ChannelRules._({
    required this.isEnabled,
    required this.agentId,
    required this.directPolicy,
    required this.allowFrom,
    required this.owners,
    required this.saysOwners,
    required this.isOwnersAccount,
    required this.groups,
    required this.showsProgress,
    required this.answersAloud,
  });

  /// [ownersId] is the sender in the chat of the account with itself, when that
  /// account is the one with which the owner writes to people. Then nobody else
  /// counts as the owner: everybody they know writes to it.
  ///
  /// [ownIds] are those of the account itself. An owner who is only named by them
  /// has not said yet from which account they write.
  factory ChannelRules.of(
    JsonMap settings, {
    String? ownersId,
    Set<String> ownIds = const {},
  }) => ChannelRules._(
    isEnabled: settings.flag('enabled'),
    agentId: _agentOf(settings),
    directPolicy: switch (settings['dm_policy']) {
      // Everybody the owner knows would be told that they have to wait.
      null when ownersId != null => DirectPolicy.allowlist,
      null || 'ask' => DirectPolicy.ask,
      'allowlist' => DirectPolicy.allowlist,
      'open' => DirectPolicy.open,
      _ => DirectPolicy.off,
    },
    allowFrom: _idsOf(settings['allow_from']),
    owners: ownersId == null ? _idsOf(settings['owners']) : {ownersId},
    saysOwners: ownersId != null || _saysOwners(settings['owners'], ownIds),
    isOwnersAccount: ownersId != null,
    groups: {
      for (final MapEntry(:key, :value)
          in (settings.object('groups') ?? const {}).entries)
        key: GroupRules._of(asJsonMap(value) ?? const {}),
    },
    showsProgress: settings.flag('show_progress', orElse: true),
    answersAloud: settings.flag('voice_replies', orElse: true),
  );

  /// Settings that concern the core. The adapter does not have to connect again
  /// when one of them changes.
  static const Set<String> keys = {
    'enabled',
    'agent',
    'dm_policy',
    'allow_from',
    'owners',
    'groups',
    'show_progress',
    'voice_replies',
  };

  final bool isEnabled;

  /// Null means the default agent. An unusable value is an empty text, which
  /// names no agent: answering as another one could show the wrong person its
  /// memory.
  final String? agentId;
  final DirectPolicy directPolicy;
  final Set<String> allowFrom;

  /// Accounts of the owner. They may write without being listed, and only their
  /// direct chats can approve actions.
  final Set<String> owners;

  /// Whether the user has said which accounts are theirs, maybe none.
  final bool saysOwners;

  /// Whether the account is the one with which the owner writes to people, so
  /// that nobody expects an agent there.
  final bool isOwnersAccount;

  /// By chat id.
  final Map<String, GroupRules> groups;
  final bool showsProgress;

  /// Whether a voice note is answered aloud as well.
  final bool answersAloud;

  bool isOwner(SenderRef sender) => _names(owners, sender);

  bool mayWrite(SenderRef sender) =>
      isOwner(sender) || _names(allowFrom, sender);

  /// The people and groups that are named in here.
  Set<String> get ids => {
    ...owners,
    ...allowFrom,
    for (final MapEntry(:key, :value) in groups.entries) ...{
      key,
      ...?value.allowFrom,
    },
  };

  /// The agent that answers in [chat]; null means the default agent.
  String? agentOf(ChatRef chat) => chat.kind == ChatKind.group
      ? groups[chat.id]?.agentId ?? agentId
      : agentId;
}

@immutable
final class GroupRules {
  const GroupRules._({
    required this.isEnabled,
    required this.needsMention,
    required this.allowFrom,
    required this.agentId,
  });

  factory GroupRules._of(JsonMap settings) => GroupRules._(
    isEnabled: settings.flag('enabled'),
    needsMention: settings.flag('require_mention', orElse: true),
    allowFrom: settings['allow_from'] == null
        ? null
        : _idsOf(settings['allow_from']),
    agentId: _agentOf(settings),
  );

  final bool isEnabled;
  final bool needsMention;

  /// Null means everybody in the group, an empty set only the owner.
  final Set<String>? allowFrom;
  final String? agentId;

  bool mayWrite(SenderRef sender) => switch (allowFrom) {
    null => true,
    final ids => _names(ids, sender),
  };
}

bool _saysOwners(Object? value, Set<String> ownIds) {
  if (value == null) return false;
  final owners = _idsOf(value);
  return owners.isEmpty || !ownIds.containsAll(owners);
}

String? _agentOf(JsonMap settings) =>
    settings['agent'] == null ? null : settings.str('agent')?.trim() ?? '';

bool _names(Set<String> ids, SenderRef sender) =>
    ids.contains(sender.id) || sender.aliases.any(ids.contains);

/// A file written by hand can hold numbers for ids.
Set<String> _idsOf(Object? value) => {
  if (value is List<Object?>)
    for (final id in value)
      if (id is String && id.trim().isNotEmpty)
        id.trim()
      else if (id is int)
        '$id',
};
