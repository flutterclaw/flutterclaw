import 'package:fc_core/fc_core.dart';

import '../api/prompt.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'legacy_people.dart';
import 'messenger_chats.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'open_access.dart';
import 'secret_transfer.dart';
import 'whatsapp_import.dart';

/// Turns the channels into `channels.<id>`.
///
/// Version 1 let everybody in when a list of senders was empty, even where the
/// setting said that only listed senders may write. Here an empty list lets
/// nobody in. Where the user had chosen that everybody may write, they still may.
/// What becomes of those who wrote is up to [OpenAccess].
final class ChannelImport {
  ChannelImport(
    this._config,
    this._files,
    this._secrets,
    this._journal,
    this._home, {
    required this._chats,
    this._whatsAppLink,
  });

  final LegacyConfig _config;
  final LegacyFiles _files;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;
  final NewHome _home;

  /// Those with a conversation.
  final MessengerChats _chats;

  /// `whatsapp-auth` of version 1.
  final LegacyFiles? _whatsAppLink;

  /// Settings by channel, filled by [run].
  final JsonMap settings = {};

  /// Where version 1 answered everybody, by channel. Filled by [run].
  final Map<String, OpenAccess> open = {};

  /// How many can start as they are.
  int count = 0;

  /// Name and password for a proxy in front of the Signal server, in the
  /// keychain.
  static const String signalLogin = 'channel_signal_login';

  /// Secrets of a channel. The adapters call them what version 1 did.
  static const Map<String, List<String>> _fields = {
    'telegram': ['token'],
    'discord': ['token'],
    'slack': ['bot_token', 'app_token'],
    'signal': [],
  };

  Future<void> run() async {
    final channels = _config.section('channels');
    for (final MapEntry(key: id, value: fields) in _fields.entries) {
      final channel = channels.object(id);
      if (channel == null) continue;
      await _journal.guard('config.json', () => _channel(id, channel, fields));
    }
    await _journal.guard('config.json', () async => _whatsApp(channels));
  }

  /// WhatsApp goes on with the link of version 1. Without one it has to be
  /// linked again, which the report says if it was on.
  ///
  /// It has no groups to go on with: every answer of version 1 to one failed.
  void _whatsApp(JsonMap channels) {
    final wasOn = channels.object('whatsapp')?.flag('enabled') ?? false;
    final found = whatsAppOfVersion1(
      _config,
      link: _whatsAppLink,
      people: _peopleOn('whatsapp'),
      chats: _chats.privateOn('whatsapp'),
    );
    if (found == null) {
      if (wasOn) _note(MigrationNoticeKind.channelUnsupported, 'whatsapp');
      return;
    }
    settings['whatsapp'] = {'enabled': wasOn, ...found.settings};
    _keepPeople('whatsapp', found.names, found.open);
    if (!wasOn) return;
    count++;
    _noteChange(found.change, 'whatsapp');
  }

  /// The chats into which version 1 sent the results of routines, with the one
  /// used last first.
  late final List<DeliveryTarget> resultsWentTo = [
    for (final chat in _chats.privateInUse)
      if (_config.section('channels').object(chat.channel) case final channel?
          when channel.flag('enabled'))
        chat,
  ];

  void _note(MigrationNoticeKind kind, String channel) =>
      _journal.note(kind, {'channel': channel});

  void _noteChange(AccessChange change, String channel) {
    if (change.notice case final kind?) _note(kind, channel);
  }

  Future<void> _channel(String id, JsonMap channel, List<String> fields) async {
    final wasOn = channel.flag('enabled');
    var isComplete = true;
    for (final name in fields) {
      final stored = channel.text(name);
      if (stored == null) {
        isComplete = false;
        continue;
      }
      final secret = await _secrets.resolve(stored, kind: 'channel', name: id);
      if (secret == null) {
        isComplete = false;
      } else {
        _secrets.keep('channel_${id}_$name', secret);
      }
    }
    final signal = id == 'signal'
        ? _signal(channel)
        : const <String, Object?>{};
    if (id == 'signal' && signal.length < 2) isComplete = false;
    // Nothing was ever entered.
    if (!wasOn && !isComplete && signal.isEmpty) return;

    final listed = {
      for (final sender in channel.list('allow_from'))
        if (sender is String || sender is int)
          if ('$sender'.trim().isNotEmpty) '$sender'.trim(),
    };
    // Slack and Signal had no policy: a list, or everybody.
    final policy =
        channel.str('dm_policy') ??
        (id == 'slack' || id == 'signal' ? 'allowlist' : 'pairing');
    final isOpen = answeredEverybody(policy, listed);
    final people = policy == 'pairing' || isOpen
        ? _peopleOn(id)
        : const LegacyPeople();
    final known = {...listed, ...people.approved.keys}..remove('*');
    final (access, change) = accessOfVersion1(policy, listed);
    final open = isOpen
        ? OpenAccess.of(id, chats: _chats.privateOn(id), known: known)
        : null;
    final allowed = {...known, ?open?.letIn};
    final groups = _chats.groupsOn(id);
    settings[id] = {
      'enabled': wasOn && isComplete,
      'dm_policy': access,
      if (allowed.isNotEmpty) 'allow_from': allowed.toList()..sort(),
      'groups': ?_groups(id, groups, listed: listed),
      ...signal,
    };
    _keepPeople(id, people.namesOf({...allowed, ...?open?.people}), open);
    if (wasOn && isComplete) count++;
    if (wasOn) _noteChange(change, id);
    if (wasOn && groups.isNotEmpty) {
      _note(MigrationNoticeKind.channelGroupsGoOn, id);
    }
  }

  /// The groups version 1 answered in, each under its condition there. Whoever
  /// was in one could write, and gets less from the agent now than then.
  JsonMap? _groups(
    String channel,
    Set<String> groups, {
    required Set<String> listed,
  }) {
    if (groups.isEmpty) return null;
    final ids = groups.toList()..sort();
    if (channel == 'discord') {
      _home.meta.write('app.channels.discord.old_groups', canonicalJson(ids));
      return null;
    }
    final people = {...listed}..remove('*');
    return {
      for (final id in ids)
        id: {
          'enabled': true,
          // It never learned the name of its bot, so it waited for none. Most
          // bots of Telegram see nothing else than what is meant for them.
          'require_mention': false,
          if (channel == 'slack' && people.isNotEmpty)
            'allow_from': people.toList()..sort(),
        },
    };
  }

  /// Where the user's own Signal server is, and the number it uses. A proxy in
  /// front of it can ask for a name and a password, for which version 1 had no
  /// field: they were in the address.
  JsonMap _signal(JsonMap channel) {
    final url = Uri.tryParse(channel.text('api_url') ?? '');
    final isUsable =
        url != null &&
        url.host.isNotEmpty &&
        (url.isScheme('http') || url.isScheme('https')) &&
        !url.hasQuery;
    if (isUsable && url.userInfo.isNotEmpty) {
      // Version 1 sent them as they are here, also a `%`, and the proxy took it.
      _secrets.keep(signalLogin, url.userInfo);
    }
    return withoutNulls({
      'url': isUsable ? '${url.replace(userInfo: '')}' : null,
      'number': channel.text('account'),
    });
  }

  /// What people called themselves, and who else could be the user, where the
  /// channel looks for it. Without names the user would have to know them by
  /// their numbers.
  void _keepPeople(
    String channel,
    Map<String, String> names,
    OpenAccess? open,
  ) {
    if (names.isNotEmpty) {
      _home.meta.write('app.channels.$channel.names', canonicalJson(names));
    }
    if (open == null) return;
    this.open[channel] = open;
    _home.meta.write(OpenAccess.keyOf(channel), open.text);
  }

  LegacyPeople _peopleOn(String channel) =>
      LegacyPeople.on(_files, channel, onDamaged: _journal.unreadable);
}
