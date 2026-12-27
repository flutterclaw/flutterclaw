import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../ports/key_store.dart';

/// The sign-in of one server, kept in the keys of its machine.
final class KeyCredentialStore implements CredentialStore {
  KeyCredentialStore(this._keys);

  static const String _name = 'hermes.credentials';
  static final Logger _log = Logger('fc.client.hermes.keys');

  final KeyStore _keys;

  @override
  Future<HermesCredentials?> read() async {
    final text = await _keys.read(_name);
    if (text == null) return null;
    try {
      final json = asJsonMap(jsonDecode(text));
      return json == null ? null : HermesCredentials.fromJson(json);
    } on FormatException {
      // Never the content: it holds the sign-in.
      _log.warning('The stored sign-in cannot be read');
      return null;
    }
  }

  @override
  Future<void> write(HermesCredentials? credentials) => credentials == null
      ? _keys.delete(_name)
      : _keys.write(_name, jsonEncode(credentials.toJson()));
}
