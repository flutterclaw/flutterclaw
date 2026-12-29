import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show bedrockRegionOf;

import '../services/shared/names.dart';
import 'imported_provider.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The accounts of version 1 that did not work any more with 2.0.0. It turned off
/// whatever was not encrypted or had an address it did not know, and left a
/// server without the key that version 1 had sent there.
final class RestOfAccounts {
  RestOfAccounts(this._trial, this._home, this._plan);

  static const String _section = 'providers';

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Providers that this plan adds or turns on.
  final Set<String> added = {};

  void run() {
    _trial.providers.foundSince200.forEach(_find);
    _trial.providers.all.forEach(_repair);
    _dropRegions();
  }

  JsonMap get _all => asJsonMap(_home.valueAt([_section])) ?? const {};

  /// 2.0.0 wrote the accounts of [company] down without their address and without
  /// their key. When that is not there any more, the user has decided about it.
  void _find(String company, ImportedProvider found) {
    final name = idFromName(company, fallback: 'custom');
    final all = _all;
    final empty = [
      for (final MapEntry(:key, :value) in all.entries)
        if (RegExp('^$name(?:-\\d+)?\$').hasMatch(key))
          if (asJsonMap(value) case final entry?
              when entry['enabled'] == false && entry['base_url'] == null)
            key,
    ];
    if (empty.isEmpty) return;
    for (final id in empty) {
      _plan
        ..changeConfig([_section, id], was: all[id], now: null)
        ..settle(MigrationNoticeKind.providerOff, 'name', id);
    }
    final isBack = all.entries.any(
      (entry) =>
          entry.key == found.id ||
          found.baseUrl != null &&
              asJsonMap(entry.value)?['base_url'] == found.baseUrl,
    );
    if (isBack || !added.add(found.id)) return;
    _plan
      ..changeConfig([_section, found.id], now: found.entry)
      ..addNotices(
        _trial,
        MigrationNoticeKind.secretMissing,
        about: {'kind': 'provider', 'name': found.id},
      );
    _takeKeys(found);
    if (found.isUsable) _plan.addedProviders += 1;
  }

  void _repair(ImportedProvider provider) {
    final ImportedProvider(:id, :baseUrl, :isOff, :isUsable) = provider;
    final there = asJsonMap(_all[id]);
    // One that was removed or is somewhere else by now is the user's.
    if (isOff || there == null || there['base_url'] != baseUrl) return;
    final wasOff = there['enabled'] == false;
    if (wasOff) {
      if (!_home.wasTold(MigrationNoticeKind.providerOff, 'name', id)) return;
      added.add(id);
      _plan
        ..changeConfig([_section, id, 'enabled'], was: false, now: true)
        ..settle(MigrationNoticeKind.providerOff, 'name', id)
        ..addNotices(
          _trial,
          MigrationNoticeKind.addressNotEncrypted,
          about: {'kind': 'provider', 'name': id},
        );
    }
    final isLent =
        _trial.providers.withLentKey.contains(provider) && !_home.hasKeys(id);
    if (isLent || _isInOldOrder(provider)) _takeKeys(provider);
    if (isUsable && (wasOff || isLent && !provider.isNearby)) {
      _plan.addedProviders += 1;
    }
  }

  void _takeKeys(ImportedProvider provider) => _plan
    ..takeSecret(_trial, 'provider.${provider.id}')
    ..takeMeta(_trial, 'credentials.${provider.id}');

  /// Whether the keys of [provider] are as 2.0.0 put them, with that of an
  /// account before the one of the model in use. Whoever has added, renamed,
  /// moved or paused one since has decided about them.
  bool _isInOldOrder(ImportedProvider provider) {
    String about(JsonMap key) =>
        canonicalJson([key['id'], key['host'], key['label'], key['paused']]);
    final there = _home.keysOf(provider.id).map(about).toList();
    final wanted = LivedHome.shownKeys(provider.hints).map(about).toList();
    final before = [...wanted]..sort();
    return '$there' == '$before' && '$wanted' != '$before';
  }

  /// For 2.0.0 Bedrock in another region than that of the account was a server of
  /// one's own, which could not answer. Its models have gone to the account.
  void _dropRegions() {
    for (final MapEntry(key: id, :value) in _all.entries) {
      final entry = asJsonMap(value);
      final url = Uri.tryParse(entry?.text('base_url') ?? '');
      final isLeftOver =
          entry?['wire'] == 'openai_chat' &&
          url != null &&
          bedrockRegionOf(url) != null &&
          _trial.providers.all.every((provider) => provider.id != id) &&
          !_home.hasKeys(id);
      if (isLeftOver) _plan.changeConfig([_section, id], was: value, now: null);
    }
  }
}
