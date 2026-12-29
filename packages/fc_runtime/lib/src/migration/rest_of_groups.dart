import 'package:fc_core/fc_core.dart';

import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The messengers of version 1 that are still in the home with the same bot or
/// number, turned on or not.
Future<Set<String>> keptMessengers(
  RestTrial trial,
  LivedHome home,
  Future<String?> Function(String name) readSecret,
) async {
  // The secret says which bot it is.
  const bots = {
    'telegram': 'channel_telegram_token',
    'discord': 'channel_discord_token',
    'slack': 'channel_slack_bot_token',
    'signal': null,
  };
  final kept = <String>{};
  for (final MapEntry(key: id, value: secret) in bots.entries) {
    final old = trial.channels.settings.object(id);
    final there = home.messenger(id);
    if (old == null || there == null) continue;
    final bot = trial.secrets.collected[secret];
    final isSame = secret == null
        ? there['url'] == old['url'] && there['number'] == old['number']
        : bot != null && await readSecret(secret) == bot;
    if (isSame) kept.add(id);
  }
  return kept;
}

/// The groups in which version 1 answered. In 2.0.0 the agent said nothing there
/// until the user agreed to it.
final class RestOfGroups {
  RestOfGroups(this._trial, this._home, this._plan, this._messengers);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Those of [keptMessengers].
  final Set<String> _messengers;

  void run() {
    for (final id in _messengers) {
      final there = _home.messenger(id)!;
      final isNew = id == 'discord' ? _ofDiscord(there) : _add(id, there);
      if (isNew && there['enabled'] == true) {
        _plan.addNotices(
          _trial,
          MigrationNoticeKind.channelGroupsGoOn,
          about: {'channel': id},
        );
      }
    }
  }

  bool _add(String channel, JsonMap there) {
    final groups =
        _trial.channels.settings.object(channel)?.object('groups') ?? const {};
    final decided = _decidedIn(channel, there);
    final known = {...there.strings('allow_from'), ...there.strings('owners')};
    var isNew = false;
    for (final MapEntry(key: id, :value) in groups.entries) {
      final rules = asJsonMap(value)!;
      final before = rules.strings('allow_from');
      final people = before.where(known.contains).toList();
      // Without anybody on the list, everybody could write.
      if (decided.contains(id) || people.isEmpty && before.isNotEmpty) continue;
      _plan.changeConfig(
        ['channels', channel, 'groups', id],
        now: {...rules, if (people.isNotEmpty) 'allow_from': people},
      );
      isNew = true;
    }
    return isNew;
  }

  bool _ofDiscord(JsonMap there) {
    const key = 'app.channels.discord.old_groups';
    final old = tryDecodeJsonObject(
      '{"ids":${_trial.home.meta.read(key) ?? '[]'}}',
    );
    final decided = _decidedIn('discord', there);
    final ids = [
      for (final id in old?.strings('ids') ?? const <String>[])
        if (!decided.contains(id)) id,
    ];
    if (ids.isEmpty || _home.meta.read(key) != null) return false;
    _plan.meta[key] = canonicalJson(ids);
    return true;
  }

  /// The groups about which the user has said something, yes or no.
  Set<String> _decidedIn(String channel, JsonMap there) => {
    ...?there.object('groups')?.keys,
    ...?tryDecodeJsonObject(_home.meta.read('app.channels.$channel.requests'))
        ?.object('denied')
        ?.keys,
  };
}
