import 'package:fc_core/fc_core.dart';

import 'legacy_config.dart';
import 'legacy_files.dart';
import 'migration_report.dart';

/// What version 1 said about WhatsApp, in the settings of version 2.
///
/// The link itself is a directory of keys, and stays where it is: the phone
/// takes it over when the agent starts, because only there is the key of the
/// store that it goes into.
final class WhatsAppFromVersion1 {
  const WhatsAppFromVersion1({
    required this.settings,
    required this.names,
    required this.change,
  });

  /// `channels.whatsapp`. Whether it is on is up to the caller.
  final JsonMap settings;

  /// What people called themselves, by their id.
  final Map<String, String> names;

  /// What is different now about who gets an answer.
  final AccessChange change;
}

/// What the user has to know about who can write to an agent now.
enum AccessChange {
  /// Nothing is different.
  none(null),

  /// They had chosen that everybody gets an answer, and everybody still does.
  staysOpen(MigrationNoticeKind.channelStaysOpen),

  /// An empty list let everybody in, which nobody had asked for.
  nowAsks(MigrationNoticeKind.channelNowAsks),

  /// To the owner's own number everybody writes. Those who are not on the list
  /// got a code or an answer.
  nowListed(MigrationNoticeKind.channelNowListed);

  const AccessChange(this.notice);

  final MigrationNoticeKind? notice;
}

/// `dm_policy` for what version 1 called [policy], and what that changes.
/// [listed] is `allow_from` as it was there. An empty one let everybody in, and
/// `*` nobody, whatever its author had in mind.
(String, AccessChange) accessOfVersion1(
  String policy,
  Set<String> listed, {
  bool isOwnNumber = false,
}) => switch (policy) {
  'disabled' => ('off', AccessChange.none),
  'open' => ('open', AccessChange.staysOpen),
  'allowlist' when listed.isNotEmpty && !listed.contains('*') => (
    'allowlist',
    AccessChange.none,
  ),
  // Whoever knows the owner would be told that they have to be accepted.
  _ when isOwnNumber => ('allowlist', AccessChange.nowListed),
  'allowlist' => ('ask', AccessChange.nowAsks),
  _ => ('ask', AccessChange.none),
};

/// Null when [link], which is `whatsapp-auth`, has no account to go on with.
/// [approved] are those the owner let in one by one, with their names.
WhatsAppFromVersion1? whatsAppOfVersion1(
  LegacyConfig config, {
  required LegacyFiles? link,
  required Map<String, String> approved,
}) {
  final credentials = asJsonMap(link?.readJson('creds.json').value);
  // Without the confirmation of the account there is no link.
  if (credentials?.text('account') == null) return null;
  final id = credentials!.object('me')?.text('id') ?? '';
  final number = _jidOfNumber.firstMatch(id)?[1];
  if (number == null) return null;

  final channel =
      config.section('channels').object('whatsapp') ??
      const <String, Object?>{};
  // Version 1 took the number for the owner's unless it was told otherwise.
  final isOwn = channel['self_chat_mode'] != false;
  final numbers = _numbersIn(credentials);
  final listed = {
    for (final sender in channel.list('allow_from'))
      if (sender is String || sender is int)
        if ('$sender'.trim().isNotEmpty) '$sender'.trim(),
  };
  final policy = channel.str('dm_policy') ?? 'pairing';
  final (access, change) = accessOfVersion1(policy, listed, isOwnNumber: isOwn);
  final names = {
    if (policy == 'pairing')
      for (final MapEntry(:key, :value) in approved.entries)
        _idOf(key, numbers): value,
  };
  final allowed = {
    for (final sender in listed)
      if (sender != '*') _idOf(sender, numbers),
    ...names.keys,
  }.toList()..sort();
  return WhatsAppFromVersion1(
    settings: {
      'account': number,
      'mode': isOwn ? 'self' : 'number',
      'dm_policy': access,
      if (isOwn) 'owners': ['self', '$number@$_server'],
      if (allowed.isNotEmpty) 'allow_from': allowed,
    },
    names: names,
    change: change,
  );
}

/// The settings for the link that version 1 left in [whatsAppDirectory], for a
/// phone that had moved in before this version could take the link over.
/// [oldDirectory] is where the settings of version 1 were, if they still are.
/// Null when there is no link to go on with.
Map<String, Object?>? version1WhatsAppSettings({
  required String whatsAppDirectory,
  required String oldDirectory,
}) {
  LegacyFiles? open(String directory) =>
      LegacyFiles.open(directory, onUnreadable: (_) {});
  final old = open(oldDirectory);
  final found = whatsAppOfVersion1(
    LegacyConfig.of(asJsonMap(old?.readJson('config.json').value) ?? const {}),
    link: open(whatsAppDirectory),
    approved: old == null ? const {} : approvedPeople(old, 'whatsapp'),
  );
  return found == null ? null : {...found.settings, 'enabled': true};
}

/// People the user let in one by one, by their id. The first versions did not
/// store their names.
Map<String, String> approvedPeople(
  LegacyFiles files,
  String channel, {
  void Function(String path)? onDamaged,
}) {
  final path = 'credentials/$channel-allowFrom.json';
  final file = files.readJson(path);
  if (file.isDamaged && file.value == null) onDamaged?.call(path);
  return {
    if (file.value case final List<Object?> people)
      for (final person in people)
        if (person is String && person.trim().isNotEmpty)
          person.trim(): ''
        else if (asJsonMap(person) case final json?)
          ?json.text('id'): json.str('name') ?? '',
  };
}

/// Those `…@s.whatsapp.net` ids that belong to a `…@lid`, by the latter, as far
/// as [link] knows them. WhatsApp has both for everybody. Version 1 called a chat
/// by the one that the last message came with, and this version by the number.
Map<String, String> numbersOfVersion1(LegacyFiles? link) =>
    _numbersIn(asJsonMap(link?.readJson('creds.json').value) ?? const {});

Map<String, String> _numbersIn(JsonMap credentials) {
  final me = credentials.object('me');
  final ourLid = _lidIn(me?['lid']);
  final ourNumber = _numberIn(me?['id']);
  final pairs = [
    for (final MapEntry(:key, :value)
        in (credentials.object('pnToLid') ?? const {}).entries)
      (_lidIn(value), _numberIn(key)),
    for (final MapEntry(:key, :value)
        in (credentials.object('lidToPn') ?? const {}).entries)
      (_lidIn(key), _numberIn(value)),
  ];
  return {
    for (final pair in pairs)
      // Version 1 noted the user and whoever they wrote to from another device
      // as one person. Then only the list for the other direction is right.
      if (pair case (final lid?, final number?)
          when ourLid == null || (lid == ourLid) == (number == ourNumber))
        lid: number,
    ?ourLid: ?ourNumber,
  };
}

/// Such an id without its device, or null for anything else.
String? _lidIn(Object? id) => switch (_jidOfLid.firstMatch('$id')?[1]) {
  final user? => '$user@lid',
  null => null,
};

String? _numberIn(Object? id) => switch (_jidOfNumber.firstMatch('$id')?[1]) {
  final user? => '$user@$_server',
  null => null,
};

/// The id by which version 2 knows the person that version 1 or its user wrote
/// down as [written]: the number where it is known.
String _idOf(String written, Map<String, String> numbers) {
  final at = written.indexOf('@');
  if (at < 0) {
    final digits = written.replaceAll(RegExp(r'[\s\-()+]'), '');
    return _digits.hasMatch(digits) ? '$digits@$_server' : written;
  }
  final user = written.substring(0, at).split(':').first;
  final server = written.substring(at + 1);
  if (server == _server || server == 'c.us') return '$user@$_server';
  return numbers['$user@$server'] ?? '$user@$server';
}

const _server = 's.whatsapp.net';
final _digits = RegExp(r'^[0-9]{5,20}$');
final _jidOfNumber = RegExp(r'^([0-9]{5,20})(?::[0-9]+)?@s\.whatsapp\.net$');
final _jidOfLid = RegExp(r'^([0-9]{1,32})(?::[0-9]+)?@lid$');
