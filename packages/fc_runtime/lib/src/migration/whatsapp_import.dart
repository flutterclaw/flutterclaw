import 'package:fc_core/fc_core.dart';

import 'legacy_config.dart';
import 'legacy_files.dart';

/// What version 1 said about WhatsApp, in the settings of version 2.
///
/// The link itself is a directory of keys, and stays where it is: the phone
/// takes it over when the agent starts, because only there is the key of the
/// store that it goes into.
final class WhatsAppFromVersion1 {
  const WhatsAppFromVersion1({
    required this.settings,
    required this.names,
    required this.isOpen,
  });

  /// `channels.whatsapp`. Whether it is on is up to the caller.
  final JsonMap settings;

  /// What people called themselves, by their id.
  final Map<String, String> names;

  /// Anybody could write to the number of the agent, and now it asks.
  final bool isOpen;
}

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
  final lids = credentials.object('lidToPn') ?? const <String, Object?>{};
  final listed = {
    for (final sender in channel.list('allow_from'))
      if (sender is String || sender is int)
        if ('$sender'.trim().isNotEmpty) '$sender'.trim(),
  };
  final policy = channel.str('dm_policy') ?? 'pairing';
  final isOpen =
      policy == 'open' ||
      listed.contains('*') ||
      policy == 'allowlist' && listed.isEmpty;
  final names = {
    if (policy == 'pairing')
      for (final MapEntry(:key, :value) in approved.entries)
        _idOf(key, lids): value,
  };
  final allowed = {
    for (final sender in listed)
      if (sender != '*') _idOf(sender, lids),
    ...names.keys,
  }.toList()..sort();
  return WhatsAppFromVersion1(
    settings: {
      'account': number,
      'mode': isOwn ? 'self' : 'number',
      'dm_policy': switch (policy) {
        'disabled' => 'off',
        // With the own number only the chat with oneself counts.
        _ when isOwn => 'allowlist',
        'allowlist' when !isOpen => 'allowlist',
        _ => 'ask',
      },
      if (isOwn) 'owners': ['self', '$number@$_server'],
      if (allowed.isNotEmpty) 'allow_from': allowed,
    },
    names: names,
    isOpen: isOpen && !isOwn && policy != 'disabled',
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

/// The id by which version 2 knows the person that version 1 or its user wrote
/// down as [written]: the number where it is known.
String _idOf(String written, JsonMap lids) {
  final at = written.indexOf('@');
  if (at < 0) {
    final digits = written.replaceAll(RegExp(r'[\s\-()+]'), '');
    return _digits.hasMatch(digits) ? '$digits@$_server' : written;
  }
  final user = written.substring(0, at).split(':').first;
  final server = written.substring(at + 1);
  if (server == _server || server == 'c.us') return '$user@$_server';
  final number = lids['$user@$server'];
  return number is String && _jidOfNumber.hasMatch(number)
      ? number
      : '$user@$server';
}

const _server = 's.whatsapp.net';
final _digits = RegExp(r'^[0-9]{5,20}$');
final _jidOfNumber = RegExp(r'^([0-9]{5,20})(?::[0-9]+)?@s\.whatsapp\.net$');
