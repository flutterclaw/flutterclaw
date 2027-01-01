/// What the screens check and derive before anything goes to a messenger.
library;

import 'dart:convert';

import '../../app/parts/address.dart';
import '../../local/this_phone.dart';

/// The messengers with a guide of their own. Others get a form made from their
/// fields.
const guidedChannels = {'whatsapp', 'telegram', 'discord', 'slack', 'signal'};

/// Whether this phone is linked to [channel] by confirming it there, instead of
/// connected with a token.
bool isLinked(ChannelView channel) => channel.id == 'whatsapp';

/// What the settings call the account of the messenger itself, when it writes to
/// itself.
const ownAccount = 'self';

/// Whether the settings say that the linked number is the user's own.
bool isOwnNumber(Map<String, Object?> settings) => settings['mode'] != 'number';

/// Whether [id] is the account that is linked, in one of its forms.
bool isLinkedAccount(Map<String, Object?> settings, String id) {
  final account = '${settings['account'] ?? ''}';
  return account.isNotEmpty &&
      (id == ownAccount || id == account || id == '$account@s.whatsapp.net');
}

/// Whether a stored value turns a [ChannelField.isSwitch] on, which is [atFirst]
/// while nothing is stored. A file may say it as a word.
bool isOn(Object? value, {bool atFirst = false}) => value == null
    ? atFirst
    : value == true ||
          const {'yes', 'true', 'on'}.contains('$value'.toLowerCase());

/// Why a typed value cannot be right.
enum FieldProblem {
  telegramToken,
  slackBotToken,
  slackAppToken,
  address,
  phoneNumber,
}

final _telegramToken = RegExp(r'\d{5,}:[A-Za-z0-9_-]{30,}');
final _slackToken = RegExp(r'xo(?:x[a-z]|app)-[A-Za-z0-9-]{10,}');

/// Marks that nobody sees: iPhones copy them around the number of a contact.
final _unseen = RegExp('[\u00ad\u200b-\u200f\u202a-\u202e\u2060-\u2069\ufeff]');

/// What somebody typed or copied, without what cannot be seen.
String seen(String text) => text.replaceAll(_unseen, '').trim();

/// A phone number without what only makes it easier to read. Between its parts
/// can also be one of the dashes of a typesetter.
String bareNumber(String text) =>
    seen(text).replaceAll(RegExp(r'[\s()./\u2010-\u2015\u2212-]'), '');

/// What is sent for [text]. A token is found inside of what was copied with it,
/// such as the whole message of BotFather, and a phone number loses its spaces.
String cleanValue(String channel, String key, String text) {
  final value = seen(text);
  return switch ((channel, key)) {
    ('telegram', 'token') =>
      _telegramToken.firstMatch(value)?.group(0) ?? value,
    ('slack', 'bot_token' || 'app_token') =>
      _slackToken.firstMatch(value)?.group(0) ?? value,
    ('signal' || 'whatsapp', 'number') => bareNumber(value),
    ('signal', 'url') => switch (readAddress(value)) {
      GoodAddress(:final url) => '$url',
      _ => value,
    },
    _ => value,
  };
}

/// What is wrong with [text], as far as can be told while it is typed. Nothing
/// while it can still become right.
FieldProblem? fieldProblem(String channel, String key, String text) {
  final value = cleanValue(channel, key, text);
  if (value.isEmpty) return null;
  bool starts(String start) =>
      start.startsWith(value) || value.startsWith(start);
  return switch ((channel, key)) {
    ('telegram', 'token') =>
      RegExp(r'^\d*(:[A-Za-z0-9_-]*)?$').hasMatch(value)
          ? null
          : FieldProblem.telegramToken,
    ('slack', 'bot_token') =>
      starts('xoxb-') ? null : FieldProblem.slackBotToken,
    ('slack', 'app_token') =>
      starts('xapp-') ? null : FieldProblem.slackAppToken,
    ('signal', 'url') => switch (readAddress(text)) {
      NoAddress() || AddressWithPassword() => FieldProblem.address,
      GoodAddress() => null,
    },
    ('signal' || 'whatsapp', 'number') =>
      RegExp(r'^\+?\d*$').hasMatch(value) &&
              (value.startsWith('+') || value.isEmpty)
          ? null
          : FieldProblem.phoneNumber,
    _ => null,
  };
}

/// Whether what goes to the server at the address [text] leaves the network of
/// the user without encryption.
bool isExposed(String channel, String key, String text) =>
    (channel, key) == ('signal', 'url') &&
    switch (readAddress(text)) {
      GoodAddress(:final isExposed) => isExposed,
      _ => false,
    };

/// Whether [text] is worth sending for the field.
bool isFilled(String channel, ChannelField field, String text) {
  final value = cleanValue(channel, field.key, text);
  if (value.isEmpty) return !field.isRequired;
  if (fieldProblem(channel, field.key, text) != null) return false;
  return switch ((channel, field.key)) {
    ('telegram', 'token') => _telegramToken.hasMatch(value),
    ('slack', 'bot_token') => value.length > 5,
    ('slack', 'app_token') => value.length > 5,
    ('signal', 'number') => value.length > 6,
    _ => true,
  };
}

/// What a Discord bot needs in a server: to see channels, write there and in
/// threads, attach files and read what was said before.
const _discordPermissions =
    (1 << 10) | (1 << 11) | (1 << 15) | (1 << 16) | (1 << 38);

/// The link that invites the bot of [token] to a server. Its first part is the
/// id of the application. Null for something that is not such a token.
Uri? discordInvite(String token) {
  final parts = token.trim().split('.');
  if (parts.length != 3) return null;
  final String id;
  try {
    id = utf8.decode(base64Url.decode(base64Url.normalize(parts.first)));
  } on FormatException {
    return null;
  }
  if (!RegExp(r'^\d{15,22}$').hasMatch(id)) return null;
  return Uri.https('discord.com', '/oauth2/authorize', {
    'client_id': id,
    'scope': 'bot applications.commands',
    'permissions': '$_discordPermissions',
  });
}

/// Where one writes to the bot. Only Telegram has a link that is made of its
/// name. With a [code], Telegram sends that when the user presses Start there.
Uri? botChat(ChannelView channel, {String? code}) {
  if (channel.id != 'telegram') return null;
  final name = RegExp(r'^@(\w{4,})$').firstMatch(channel.accountName ?? '');
  return name == null
      ? null
      : Uri.https('t.me', '/${name[1]}', code == null ? null : {'start': code});
}

/// The part of the settings that says who may write.
final class Access {
  Access(Map<String, Object?> settings)
    : policy = switch (settings['dm_policy']) {
        null when settings['mode'] == 'self' => 'allowlist',
        null || 'ask' => 'ask',
        'allowlist' => 'allowlist',
        'open' => 'open',
        _ => 'off',
      },
      owners = _ids(settings['owners']),
      people = _ids(settings['allow_from'])
          .where((id) => !_ids(settings['owners']).contains(id))
          .toList(),
      allowFrom = _ids(settings['allow_from']),
      groups = {
        if (settings['groups'] case final Map<Object?, Object?> groups)
          for (final MapEntry(:key, :value) in groups.entries)
            if (value case final Map<Object?, Object?> rules)
              '$key': {
                for (final MapEntry(:key, :value) in rules.entries)
                  '$key': value,
              },
      },
      _linked = {
        for (final id in _ids(settings['owners']))
          if (isLinkedAccount(settings, id)) id,
      };

  /// Owners that are the linked account itself.
  final Set<String> _linked;

  /// `ask`, `allowlist`, `open` or `off`.
  final String policy;
  final List<String> owners;

  /// May write without being an owner.
  final List<String> people;
  final List<String> allowFrom;

  /// The rules of each group, by its id.
  final Map<String, Map<String, Object?>> groups;

  static List<String> _ids(Object? value) => [
    if (value is List<Object?>)
      for (final id in value)
        if ('$id'.trim().isNotEmpty) '$id'.trim(),
  ];

  /// Nobody but the linked account itself is let in, and nobody can ask either.
  bool get isClosed =>
      policy == 'allowlist' &&
      people.every(_linked.contains) &&
      owners.every(_linked.contains);

  /// Whether anybody but the user can get an answer, or a word.
  bool get hasOthers =>
      policy == 'ask' ||
      policy == 'open' ||
      groups.isNotEmpty ||
      policy == 'allowlist' && allowFrom.isNotEmpty;

  /// Nobody has said yet which account is the user's own.
  bool get isWaitingForUser =>
      policy == 'ask' && people.isEmpty && owners.every(_linked.contains);

  /// The settings with [id] as an owner.
  Map<String, Object?> withOwner(String id) => {
    'owners': {...owners, id}.toList(),
  };

  /// The settings without [id], as an owner and otherwise.
  Map<String, Object?> without(String id) => {
    // An empty list would say that the user has no account here.
    if (owners.contains(id))
      'owners': [
        for (final owner in owners)
          if (owner != id) owner,
      ],
    'allow_from': [
      for (final other in allowFrom)
        if (other != id) other,
    ],
  };

  /// The settings with [id] as before [without].
  Map<String, Object?> withPerson(
    String id, {
    required bool isOwner,
    required bool isAllowed,
  }) => {
    if (isOwner) ...withOwner(id),
    if (isAllowed) 'allow_from': {...allowFrom, id}.toList(),
  };

  Map<String, Object?> withGroup(String id, Map<String, Object?> rules) => {
    'groups': {...groups, id: rules},
  };

  Map<String, Object?> withoutGroup(String id) => {
    'groups': {...groups, id: null},
  };

  /// The settings with [rule] of a group changed. Null takes the rule away.
  Map<String, Object?> withRule(String id, String rule, Object? value) => {
    'groups': {
      ...groups,
      id: {...?groups[id], rule: value},
    },
  };
}

/// What to save to get from [before] to [after]. Saved settings are merged, so a
/// group that is gone has to be named with null.
Map<String, Object?> settingsPatch(
  Map<String, Object?> before,
  Map<String, Object?> after,
) => {
  for (final MapEntry(:key, :value) in after.entries)
    if (!identical(before[key], value))
      key: value is Map<Object?, Object?>
          ? {
              if (before[key] case final Map<Object?, Object?> old)
                for (final id in old.keys) id: null,
              ...value,
            }
          : value,
};
