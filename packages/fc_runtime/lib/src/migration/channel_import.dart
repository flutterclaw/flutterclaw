import 'package:fc_core/fc_core.dart';

import '../api/prompt.dart';
import '../services/shared/text.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';
import 'whatsapp_import.dart';

/// Turns the channels into `channels.<id>`.
///
/// Version 1 let everybody in when a list of senders was empty, even where the
/// setting said that only listed senders may write. Here an empty list lets
/// nobody in. Where the user had chosen that everybody may write, they still may.
final class ChannelImport {
  ChannelImport(
    this._config,
    this._files,
    this._secrets,
    this._journal,
    this._home, {
    this._whatsAppLink,
  });

  final LegacyConfig _config;
  final LegacyFiles _files;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;
  final NewHome _home;

  /// `whatsapp-auth` of version 1.
  final LegacyFiles? _whatsAppLink;

  /// Settings by channel, filled by [run].
  final JsonMap settings = {};

  /// How many can start as they are.
  int count = 0;

  /// Secrets of a channel. The adapters call them what version 1 did.
  static const Map<String, List<String>> _fields = {
    'telegram': ['token'],
    'discord': ['token'],
    'slack': ['bot_token', 'app_token'],
    'signal': [],
  };

  /// [groups] are the ids of the groups with a conversation, by channel.
  Future<void> run({required Map<String, Set<String>> groups}) async {
    final channels = _config.section('channels');
    for (final MapEntry(key: id, value: fields) in _fields.entries) {
      final channel = channels.object(id);
      if (channel == null) continue;
      await _journal.guard(
        'config.json',
        () => _channel(id, channel, fields, groups[id] ?? const {}),
      );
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
      approved: _approved('whatsapp'),
    );
    if (found == null) {
      if (wasOn) _note(MigrationNoticeKind.channelUnsupported, 'whatsapp');
      return;
    }
    settings['whatsapp'] = {'enabled': wasOn, ...found.settings};
    _keepNames('whatsapp', found.names);
    if (!wasOn) return;
    count++;
    _noteChange(found.change, 'whatsapp');
  }

  /// Where the results of routines go on arriving. Version 1 sent them into the
  /// chats that were in use, whoever was there, and so this is only known when
  /// there is a single one, with the only person who may write. Null otherwise,
  /// and the results are in the app. Call it after [run].
  DeliveryTarget? onlyChat(Map<String, Set<String>> directChats) {
    final inUse = [
      for (final MapEntry(key: id, value: chats) in directChats.entries)
        if (settings.object(id) case final channel?
            when channel.flag('enabled'))
          for (final chat in chats)
            (DeliveryTarget(channel: id, chatId: chat), channel),
    ];
    return switch (inUse) {
      [(final chat, final channel)] when isOnlyForTheUser(chat, channel) =>
        chat,
      _ => null,
    };
  }

  /// Whether nobody but the user can read [chat], with [channel] as the settings
  /// of its messenger.
  static bool isOnlyForTheUser(DeliveryTarget chat, JsonMap channel) =>
      switch (_readers(channel)) {
        // Discord did not say which chats were groups. In Slack a chat has
        // another id than the person.
        [final person] =>
          chat.channel == 'slack' ||
              chat.channel != 'discord' &&
                  _digits(chat.chatId) == _digits(person),
        _ => false,
      };

  /// Whether somebody can read what is sent with [channel] as the settings of a
  /// messenger.
  static bool hasReaders(JsonMap channel) => _readers(channel).isNotEmpty;

  /// Who may be the user. With their own number it is only that number: the
  /// others are people they let in, who must not get what the user asked for.
  static List<String> _readers(JsonMap channel) => channel['mode'] == 'self'
      ? ['${channel['account']}']
      : channel.strings('allow_from');

  static String _digits(String id) =>
      id.split(RegExp('[:@]')).first.replaceAll(RegExp(r'\D'), '');

  void _note(MigrationNoticeKind kind, String channel) =>
      _journal.note(kind, {'channel': channel});

  void _noteChange(AccessChange change, String channel) {
    if (change.notice case final kind?) _note(kind, channel);
  }

  Future<void> _channel(
    String id,
    JsonMap channel,
    List<String> fields,
    Set<String> groups,
  ) async {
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
    final approved = policy == 'pairing'
        ? _approved(id)
        : const <String, String>{};
    final (access, change) = accessOfVersion1(policy, listed);
    final allowed = {...listed, ...approved.keys}..remove('*');
    settings[id] = {
      'enabled': wasOn && isComplete,
      'dm_policy': access,
      if (allowed.isNotEmpty) 'allow_from': allowed.toList()..sort(),
      'groups': ?_groups(id, groups, listed: listed),
      ...signal,
    };
    _keepNames(id, approved);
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

  /// Where the user's own Signal server is, and the number it uses.
  JsonMap _signal(JsonMap channel) {
    final url = Uri.tryParse(channel.text('api_url') ?? '');
    final isUsable =
        url != null &&
        url.host.isNotEmpty &&
        (url.isScheme('http') || url.isScheme('https')) &&
        url.userInfo.isEmpty &&
        !url.hasQuery;
    return withoutNulls({
      'url': isUsable ? '$url' : null,
      'number': channel.text('account'),
    });
  }

  /// What people called themselves, where the channel looks for it. Without it the
  /// user would have to know them by their numbers.
  void _keepNames(String channel, Map<String, String> people) {
    final names = {
      for (final MapEntry(:key, :value) in people.entries)
        if (oneLine(value) case final name when name.isNotEmpty)
          key: shorten(name, 80),
    };
    if (names.isEmpty) return;
    _home.meta.write('app.channels.$channel.names', canonicalJson(names));
  }

  Map<String, String> _approved(String channel) =>
      approvedPeople(_files, channel, onDamaged: _journal.unreadable);
}
