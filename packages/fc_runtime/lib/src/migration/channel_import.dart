import 'package:fc_core/fc_core.dart';

import '../services/shared/text.dart';
import 'legacy_config.dart';
import 'legacy_files.dart';
import 'migration_journal.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'secret_transfer.dart';

/// Turns the channels into `channels.<id>`.
///
/// Version 1 let everybody in when a list of senders was empty, even where the
/// setting said that only listed senders may write. Here an empty list lets
/// nobody in.
final class ChannelImport {
  ChannelImport(
    this._config,
    this._files,
    this._secrets,
    this._journal,
    this._home,
  );

  final LegacyConfig _config;
  final LegacyFiles _files;
  final SecretTransfer _secrets;
  final MigrationJournal _journal;
  final NewHome _home;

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

  /// [groups] are the channels that had conversations in groups.
  Future<void> run({required Set<String> groups}) async {
    final channels = _config.section('channels');
    for (final MapEntry(key: id, value: fields) in _fields.entries) {
      final channel = channels.object(id);
      if (channel == null) continue;
      await _journal.guard(
        'config.json',
        () => _channel(id, channel, fields, hasGroups: groups.contains(id)),
      );
    }
    if (channels.object('whatsapp')?.flag('enabled') ?? false) {
      _journal.note(MigrationNoticeKind.channelUnsupported, {
        'channel': 'whatsapp',
      });
    }
  }

  Future<void> _channel(
    String id,
    JsonMap channel,
    List<String> fields, {
    required bool hasGroups,
  }) async {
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
    final isOpen =
        policy == 'open' ||
        listed.contains('*') ||
        policy == 'allowlist' && listed.isEmpty;
    final allowed = {...listed, ...approved.keys}..remove('*');
    settings[id] = {
      'enabled': wasOn && isComplete,
      'dm_policy': switch (policy) {
        'disabled' => 'off',
        'allowlist' when !isOpen => 'allowlist',
        _ => 'ask',
      },
      if (allowed.isNotEmpty) 'allow_from': allowed.toList()..sort(),
      ...signal,
    };
    _keepNames(id, approved);
    if (wasOn && isComplete) count++;
    if (wasOn && isOpen) {
      _journal.note(MigrationNoticeKind.channelNowAsks, {'channel': id});
    }
    if (wasOn && hasGroups) {
      _journal.note(MigrationNoticeKind.channelGroupsOff, {'channel': id});
    }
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

  /// People the user let in one by one, by their id. The first versions did not
  /// store their names.
  Map<String, String> _approved(String channel) {
    final path = 'credentials/$channel-allowFrom.json';
    final file = _files.readJson(path);
    if (file.isDamaged && file.value == null) _journal.unreadable(path);
    return {
      if (file.value case final List<Object?> people)
        for (final person in people)
          if (person is String && person.trim().isNotEmpty)
            person.trim(): ''
          else if (asJsonMap(person) case final json?)
            ?json.text('id'): json.str('name') ?? '',
    };
  }
}
