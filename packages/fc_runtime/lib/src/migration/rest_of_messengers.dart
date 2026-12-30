import 'package:fc_core/fc_core.dart';

import 'channel_import.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'open_access.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The messengers of version 1 that are still in the home with the same bot or
/// number, turned on or not, and what 2.0.0 had no place for: who wrote where
/// everybody could, and a Signal server that wants a name and a password.
final class RestOfMessengers {
  RestOfMessengers(this._trial, this._home, this._readSecret);

  final RestTrial _trial;
  final LivedHome _home;
  final Future<String?> Function(String name) _readSecret;

  /// The settings of each, as they are going to be.
  JsonMap get settings => _settings;
  JsonMap _settings = {};

  /// Call it first.
  Future<void> find() async {
    // The secret says which bot it is.
    const bots = {
      'telegram': 'channel_telegram_token',
      'discord': 'channel_discord_token',
      'slack': 'channel_slack_bot_token',
    };
    for (final MapEntry(key: id, value: secret) in bots.entries) {
      final there = _home.messenger(id);
      final bot = _trial.secrets.collected[secret];
      if (there == null || bot == null || _of(id) == null) continue;
      if (await _readSecret(secret) == bot) _settings[id] = there;
    }
    final (signal, old) = (_home.messenger('signal'), _of('signal'));
    if (signal != null && old != null && signal['number'] == old['number']) {
      if (signal['url'] == old['url'] || await _hasNoAddress(signal, old)) {
        _settings['signal'] = signal;
      }
    }
  }

  /// [id] as version 1 had it, with what this version makes of that.
  JsonMap? _of(String id) => _trial.channels.settings.object(id);

  /// Whether 2.0.0 has left the server out, and nobody has said anything since.
  Future<bool> _hasNoAddress(JsonMap signal, JsonMap old) async =>
      signal['url'] == null &&
      signal['enabled'] == false &&
      old['url'] != null &&
      _trial.secrets.collected[ChannelImport.signalLogin] != null &&
      await _readSecret(ChannelImport.signalLogin) == null;

  void run(RestPlan plan) {
    _settings = {
      for (final MapEntry(key: id, :value) in _settings.entries)
        id: _withPeople(id, _withAddress(id, asJsonMap(value)!, plan), plan),
    };
    const whatsApp = 'whatsapp';
    // Its settings are made when the user takes the old link up.
    if (_home.messenger(whatsApp) == null) _offer(whatsApp, plan);
    // For 2.0.0 it had to be linked again. This version offers to go on.
    if (_of(whatsApp) != null) {
      plan.settle(MigrationNoticeKind.channelUnsupported, 'channel', whatsApp);
    }
  }

  JsonMap _withAddress(String id, JsonMap there, RestPlan plan) {
    final old = _of(id)!;
    if (id != 'signal' || there['url'] == old['url']) return there;
    plan
      ..changeConfig([_channels, id, 'url'], now: old['url'])
      ..changeConfig(
        [_channels, id, 'enabled'],
        was: false,
        now: old['enabled'],
      )
      ..takeSecret(_trial, ChannelImport.signalLogin);
    return {...there, 'url': old['url'], 'enabled': old['enabled']};
  }

  /// Whoever the user has decided about since stays as they are.
  JsonMap _withPeople(String id, JsonMap there, RestPlan plan) {
    final policy = there['dm_policy'] ?? 'ask';
    if (there['owners'] != null || policy != 'ask' && policy != 'open') {
      return there;
    }
    final denied = _home.deniedOn(id);
    _offer(id, plan, but: {...denied, ...there.strings(_allowFrom)});
    if (there[_allowFrom] != null) return there;
    final letIn = [
      for (final person in _of(id)!.strings(_allowFrom))
        if (!denied.contains(person)) person,
    ];
    if (letIn.isEmpty) return there;
    plan.changeConfig([_channels, id, _allowFrom], now: letIn);
    return {...there, _allowFrom: letIn};
  }

  static const String _channels = 'channels';
  static const String _allowFrom = 'allow_from';

  /// Offers those who could be the user, [but] not these.
  void _offer(String id, RestPlan plan, {Set<String> but = const {}}) {
    final open = _trial.channels.open[id];
    if (open == null) return;
    final key = OpenAccess.keyOf(id);
    if (_home.meta.read(key) == null) {
      if (open.without(but).text case final text?) plan.meta[key] = text;
    }
    final names = 'app.channels.$id.names';
    final known = tryDecodeJsonObject(_trial.home.meta.read(names));
    if (known == null) return;
    plan.meta[names] = canonicalJson({
      for (final MapEntry(:key, :value) in known.entries)
        if (!but.contains(key)) key: value,
      ...?tryDecodeJsonObject(_home.meta.read(names)),
    });
  }
}
