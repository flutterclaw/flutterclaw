import 'package:fc_core/fc_core.dart' show Clock;
import 'package:fc_runtime/fc_runtime.dart' show KeyValueStore;

import '../adapter/channel_adapter.dart';

/// The account a channel was connected with the last time.
final class KnownAccount {
  KnownAccount(this._storage, String channel, {required this._clock})
    : _idKey = 'channels.$channel.account',
      _nameKey = 'channels.$channel.account_name',
      _sinceKey = 'channels.$channel.account_since';

  final KeyValueStore _storage;
  final String _idKey;
  final String _nameKey;
  final String _sinceKey;
  final Clock _clock;

  String? get id => _storage.read(_idKey);
  String? get name => _storage.read(_nameKey);

  /// Whether there was another one than [account] before.
  bool isOther(ChannelAccount account) => id != null && id != account.id;

  /// Whether another account was there at the time [at]. Messages of then are not
  /// those that have the same ids now: every bot of Telegram counts the ones of
  /// its private chats from the beginning.
  bool isNewerThan(DateTime at) =>
      switch (int.tryParse(_storage.read(_sinceKey) ?? '')) {
        final since? => at.millisecondsSinceEpoch < since,
        null => false,
      };

  void keep(ChannelAccount account) {
    if (isOther(account)) {
      _storage.write(_sinceKey, '${_clock.now().millisecondsSinceEpoch}');
    }
    if (id != account.id) _storage.write(_idKey, account.id);
    if (name != account.name) _storage.write(_nameKey, account.name);
  }
}
