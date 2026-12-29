import 'package:fc_runtime/fc_runtime.dart' show KeyValueStore;

import '../adapter/channel_adapter.dart';

/// The account a channel was connected with the last time.
final class KnownAccount {
  KnownAccount(this._storage, String channel)
    : _idKey = 'channels.$channel.account',
      _nameKey = 'channels.$channel.account_name';

  final KeyValueStore _storage;
  final String _idKey;
  final String _nameKey;

  String? get id => _storage.read(_idKey);
  String? get name => _storage.read(_nameKey);

  /// Whether there was another one than [account] before.
  bool isOther(ChannelAccount account) => id != null && id != account.id;

  void keep(ChannelAccount account) {
    if (id != account.id) _storage.write(_idKey, account.id);
    if (name != account.name) _storage.write(_nameKey, account.name);
  }
}
