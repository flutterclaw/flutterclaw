import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Why the Keychain or the Keystore did not do what was asked.
enum VaultFault {
  /// It may work later: the phone has not been unlocked yet, or the service of
  /// the system did not answer.
  unavailable,

  /// This one value can never be read again.
  valueLost,

  /// The key that protects all values is gone, as after a backup was restored
  /// on another phone.
  allLost,
}

final class VaultException implements Exception {
  const VaultException(this.fault, this.detail);

  final VaultFault fault;

  /// The code of the platform. Never a value or a name.
  final String detail;

  @override
  String toString() => 'VaultException.${fault.name}: $detail';
}

/// The Keychain or the Keystore, without any logic. Fails with a
/// [VaultException] and nothing else.
abstract interface class SecretVault {
  Future<String?> read(String key);

  /// With [startsOver], a vault whose key is lost is emptied first.
  Future<void> write(String key, String value, {bool startsOver = false});

  Future<void> delete(String key, {bool startsOver = false});
}

/// [SecretVault] with flutter_secure_storage.
///
/// Its default on Android deletes values it cannot read, and everything when
/// the key does not fit. That would turn a hiccup of the Keystore into lost
/// accounts, so it is only allowed when a new value replaces them anyway.
final class PluginVault implements SecretVault {
  const PluginVault();

  static const _careful = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: _apple,
  );
  static const _startingOver = FlutterSecureStorage(iOptions: _apple);

  /// Routines run while the phone is locked, but nothing travels to another
  /// phone. Values of version 1 with another level are found all the same: the
  /// plugin looks for the name alone, and a write moves them to this level.
  static const _apple = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  static FlutterSecureStorage _storage({required bool startsOver}) =>
      startsOver ? _startingOver : _careful;

  @override
  Future<String?> read(String key) => _calling(() => _careful.read(key: key));

  @override
  Future<void> write(String key, String value, {bool startsOver = false}) =>
      _calling(
        () => _storage(startsOver: startsOver).write(key: key, value: value),
      );

  @override
  Future<void> delete(String key, {bool startsOver = false}) =>
      _calling(() => _storage(startsOver: startsOver).delete(key: key));

  static Future<T> _calling<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error, stack) {
      Error.throwWithStackTrace(
        VaultException(_faultOf(error), _detailOf(error)),
        stack,
      );
    }
  }

  /// Android reports every failure with one code. What it means is only in the
  /// message of the plugin and in the stack trace it sends along.
  static VaultFault _faultOf(PlatformException error) {
    final message = error.message ?? '';
    if (message.contains('after algorithm change')) return VaultFault.allLost;
    final details = error.details;
    if (details is String && _undecipherable.hasMatch(details)) {
      return VaultFault.valueLost;
    }
    return VaultFault.unavailable;
  }

  /// The name of the first exception in a Java stack trace, at the start of a
  /// line.
  static final RegExp _undecipherable = RegExp(
    r'^(?:Caused by: )?javax\.crypto\.(?:AEADBadTag|BadPadding)Exception',
    multiLine: true,
  );

  /// On iOS the details are the number of the Keychain error.
  static String _detailOf(PlatformException error) => switch (error.details) {
    final int status => 'Keychain $status',
    _ => error.code,
  };
}
