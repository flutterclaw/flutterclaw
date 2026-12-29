import 'package:fc_core/fc_core.dart';

import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The groups in which version 1 answered. In 2.0.0 the agent said nothing there
/// until the user agreed to it.
final class RestOfGroups {
  RestOfGroups(this._trial, this._home, this._plan, this._messengers);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Settings of those that are still what they were.
  final JsonMap _messengers;

  void run() {
    for (final id in _messengers.keys) {
      final there = _messengers.object(id)!;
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
    ..._home.deniedOn(channel),
  };
}
