import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show bedrockRegionOf, knownProviderInfos;

import '../services/shared/names.dart';
import 'imported_provider.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'provider_import.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The accounts of version 1 that did not work any more with 2.0.0. It turned off
/// whatever was not encrypted or had an address it did not know, dropped the keys
/// of the latter, and left a server without the key that version 1 had sent there.
final class RestOfAccounts {
  RestOfAccounts(this._trial, this._home, this._plan, this._readSecret);

  static const String _section = 'providers';
  static const MigrationNoticeKind _off = MigrationNoticeKind.providerOff;

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Reads the keychain of this version.
  final Future<String?> Function(String name) _readSecret;

  late final JsonMap _all = asJsonMap(_home.valueAt([_section])) ?? const {};

  /// Providers that this plan adds, turns on or gives a key.
  final Set<String> added = {};

  Future<void> run() async {
    final ProviderImport(:foundSince200, :all) = _trial.providers;
    // These come first, because they can lend the others their keys.
    for (final provider in {...foundSince200.values, ...all}) {
      if (provider.isOff) {
        _tellWhy(provider.id);
        continue;
      }
      await _repair(provider, [
        for (final MapEntry(key: company, :value) in foundSince200.entries)
          if (value == provider) ..._emptyOf(company),
      ]);
    }
    // 2.0.0 also made one for a model or a key whose account was gone. This
    // version has them, too, for an address that is none.
    if (!all.any((provider) => provider.isUnknown)) {
      final ofAccounts = foundSince200.keys.expand(_emptyOf).toSet();
      _drop(_all.keys.where((id) => _isEmpty(id) && !ofAccounts.contains(id)));
    }
    _dropRegions();
  }

  /// Says why the account [id] is off, if it still is since 2.0.0, which did not
  /// say it.
  void _tellWhy(String id) {
    final isOff = asJsonMap(_all[id])?['enabled'] == false;
    if (!isOff || !_home.wasTold(_off, 'name', id)) return;
    _plan
      ..settle(_off, 'name', id)
      ..addNotices(_trial, _off, about: {'name': id});
  }

  /// Whether 2.0.0 wrote [id] down without an address and turned it off. A company
  /// has none either, but then it is the user who turned it off.
  bool _isEmpty(String id) => switch (asJsonMap(_all[id])) {
    final entry? =>
      entry['enabled'] == false &&
          entry['base_url'] == null &&
          knownProviderInfos.every((info) => info.id != id),
    null => false,
  };

  /// What 2.0.0 made of the accounts of [company], which it did not know. When it
  /// is not there any more, the user has decided about them.
  Iterable<String> _emptyOf(String company) {
    final name = idFromName(company, fallback: 'custom');
    final id = RegExp('^$name(?:-\\d+)?\$');
    return _all.keys.where((it) => id.hasMatch(it) && _isEmpty(it));
  }

  void _drop(Iterable<String> ids) {
    for (final id in ids) {
      _plan
        ..changeConfig([_section, id], was: _all[id], now: null)
        ..settle(_off, 'name', id);
    }
  }

  /// Makes [provider] of what is in the home. [empty] is what 2.0.0 made of its
  /// accounts that it did not know.
  Future<void> _repair(ImportedProvider provider, List<String> empty) async {
    final ImportedProvider(:id, :baseUrl, :in200) = provider;
    final there = asJsonMap(_all[id]);
    final wasOn = there != null && there['enabled'] != false;
    final before = _home.keysOf(id);
    final isAsLeft = _look(before) == _look(LivedHome.shownKeys(in200.hints));
    if (there == null) {
      // The user has removed it.
      if (empty.isEmpty) return;
      final isBack =
          baseUrl != null &&
          _all.values.any((it) => asJsonMap(it)?['base_url'] == baseUrl);
      if (isBack) return _drop(empty);
    } else {
      // One that is somewhere else by now is the user's, and so is one that they
      // have turned off.
      final at = there['base_url'];
      final isInPlace = at == baseUrl || isAsLeft && at == in200.baseUrl;
      if (!isInPlace || !wasOn && !_home.wasTold(_off, 'name', id)) return;
    }

    final part = provider.withKeys([
      for (final key in provider.keys)
        if (await _comesBack(key, isAsLeft: isAsLeft)) key,
    ]);
    // The user has removed those that 2.0.0 had.
    if (there == null && part.keys.isEmpty && provider.keys.isNotEmpty) return;
    _bring(part, there);
    final hasNewKey = await _giveKeys(part, before, isAsLeft: isAsLeft);
    if (!wasOn || hasNewKey) added.add(id);
    // 2.0.0 had counted companies and servers at home also without a key.
    final wasCounted =
        wasOn && (before.isNotEmpty || baseUrl == null || part.isNearby);
    if (!wasCounted && (!wasOn || hasNewKey) && part.isUsable) {
      _plan.addedProviders += 1;
    }
    _drop(empty);
  }

  /// Puts [provider] into the settings in the place of what is [there].
  void _bring(ImportedProvider provider, JsonMap? there) {
    final ImportedProvider(:id, :baseUrl, :region, :entry) = provider;
    final about = {'kind': 'provider', 'name': id};
    if (there == null) {
      _plan
        ..changeConfig([_section, id], now: entry)
        ..addNotices(_trial, MigrationNoticeKind.secretMissing, about: about);
      return;
    }
    void change(String key, Object? now) =>
        _plan.changeConfig([_section, id, key], was: there[key], now: now);
    if (there['base_url'] != baseUrl) {
      change('base_url', baseUrl);
      change('region', region);
    }
    if (there['enabled'] == false) {
      change('enabled', true);
      _plan
        ..settle(_off, 'name', id)
        ..addNotices(
          _trial,
          MigrationNoticeKind.addressNotEncrypted,
          about: about,
        );
    }
  }

  /// Whether [key] of version 1 belongs to its provider now, whose keys may be
  /// [isAsLeft] by 2.0.0. Those that it had there are there still, or the user has
  /// removed them.
  Future<bool> _comesBack(ImportedKey key, {required bool isAsLeft}) async =>
      switch (key) {
        ImportedKey(:final company?) => _emptyOf(company).isNotEmpty,
        // A server that has got one of its own meanwhile needs no other.
        ImportedKey(formerPlace: final place?) =>
          isAsLeft && await _isStillAt(place, key.secret),
        _ => isAsLeft,
      };

  /// Whether the provider [id] has not lost the key [secret] with 2.0.0. One
  /// without an address never had it there.
  Future<bool> _isStillAt(String id, String secret) async =>
      _isEmpty(id) || (await _keysAt(id)).any((key) => key['secret'] == secret);

  /// The keys in the keychain for the account [id], with those of this plan.
  Future<List<JsonMap>> _keysAt(String id) async {
    final name = 'provider.$id';
    final text = _plan.secrets[name] ?? await _readSecret(name);
    return tryDecodeJsonObject(text)?.objects('credentials') ?? const [];
  }

  /// Stores the keys of [provider], where there were those [before]. Whoever has
  /// added, renamed, moved or paused one since has decided about them, so new ones
  /// go behind theirs then. Returns whether there is one more.
  Future<bool> _giveKeys(
    ImportedProvider provider,
    List<JsonMap> before, {
    required bool isAsLeft,
  }) async {
    final ImportedProvider(:id, :keys, :secret, :hints) = provider;
    if (keys.isEmpty) return false;
    void store(List<JsonMap> all, List<JsonMap> shown) {
      _plan.secrets['provider.$id'] = jsonEncode({'credentials': all});
      _plan.meta['credentials.$id'] = jsonEncode({'accounts': shown});
    }

    final all = tryDecodeJsonObject(secret)!.objects('credentials');
    final shown = LivedHome.shownKeys(hints);
    if (isAsLeft) {
      if (_look(shown) != _look(before)) store(all, shown);
      return keys.length > before.length;
    }
    final (allThere, shownThere) = ([...await _keysAt(id)], [...before]);
    bool isTaken(String id) =>
        allThere.followedBy(shownThere).any((key) => key['id'] == id);
    for (final (index, key) in all.indexed) {
      // The app can have died when it was in the keychain and nowhere else.
      final known = allThere
          .where((it) => it['secret'] == key['secret'])
          .firstOrNull;
      final id = known?['id'] ?? uniqueId('key-v1', isTaken);
      if (known == null) allThere.add({...key, 'id': id});
      if (shownThere.every((it) => it['id'] != id)) {
        shownThere.add({...shown[index], 'id': id});
      }
    }
    final hasMore = shownThere.length > before.length;
    if (hasMore) store(allThere, shownThere);
    return hasMore;
  }

  /// What matters of the keys in [hints], to find out whether they were changed.
  static String _look(List<JsonMap> hints) => canonicalJson([
    for (final key in hints)
      [key['id'], key['host'], key['label'], key['paused']],
  ]);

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
