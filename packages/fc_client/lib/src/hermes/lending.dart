import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../api/trouble.dart';
import '../ports/key_store.dart';
import '../ports/loans.dart';

final Logger _log = Logger('fc.client.hermes.lending');

/// The shell of this phone as the connection sees it. Which bridge stands
/// behind it, if any, can change at any time.
final class LentShell implements DevicePort {
  DeviceBridge? _bridge;
  StreamSubscription<void>? _watch;
  HermesServerFeatures _features = const HermesServerFeatures();
  DeclareDevice? _declare;

  /// Called when a command starts or ends.
  void Function() onActivity = () {};

  bool get isWorking => _bridge?.running.isNotEmpty ?? false;

  set bridge(DeviceBridge? value) {
    final before = _bridge;
    if (identical(before, value)) return;
    _bridge = value;
    unawaited(_watch?.cancel());
    _watch = value?.changes.listen((_) => onActivity());
    final declare = _declare;
    if (before != null) {
      before.disconnected();
      if (declare != null && value == null) {
        // The server must not keep offering what is no longer there.
        unawaited(
          declare({'device_id': before.settings.deviceId, 'mode': 'off'})
              .catchError((Object error) {
                _log.info('The server was not told: ${error.runtimeType}');
              }),
        );
      }
    }
    if (declare != null) value?.connected(_features, declare);
    onActivity();
  }

  @override
  void connected(HermesServerFeatures features, DeclareDevice declare) {
    _features = features;
    _declare = declare;
    _bridge?.connected(features, declare);
  }

  @override
  void disconnected() {
    _declare = null;
    _bridge?.disconnected();
  }

  @override
  Future<JsonMap> handle(String requestId, String method, JsonMap params) {
    final bridge = _bridge;
    if (bridge == null) {
      throw const RpcError(
        RpcError.methodNotFoundCode,
        'This phone shares no shell',
      );
    }
    return bridge.handle(requestId, method, params);
  }

  @override
  void withdrawn(String requestId) => _bridge?.withdrawn(requestId);

  Future<void> close() async {
    _declare = null;
    await _watch?.cancel();
  }
}

/// Gives the agents of one server what the user lends to it: the data of this
/// phone, and its shell.
final class Lending {
  Lending({
    required this._loans,
    required this._machineId,
    required this._api,
    required this._connection,
    required this._shell,
    required this._keys,
    required this._clock,
    required this._onActivity,
    required this._onWarning,
  }) {
    _changes = _loans.changes
        .where((id) => id == _machineId)
        .listen((_) => unawaited(apply()));
  }

  static const String _keyName = 'hermes.device';

  /// The plugin of the server through which its agents reach a phone.
  static const String _plugin = 'hermes-mobile-app-connector';

  final Loans _loans;
  final String _machineId;
  final HermesApi _api;
  final HermesConnection _connection;
  final LentShell _shell;
  final KeyStore _keys;
  final Clock _clock;

  /// Called when a request of an agent begins or ends.
  final void Function() _onActivity;

  /// Called with what keeps the agents from the data of this phone. Null when
  /// nothing does.
  final void Function(Trouble? warning) _onWarning;
  int _requests = 0;

  /// Whether an agent is using the data of this phone at this moment.
  bool get isWorking => _requests > 0;

  late final StreamSubscription<String> _changes;
  DeviceAccessClient? _access;
  Object? _lentWith;

  /// One change after the other, so that an older one cannot come into force
  /// after a newer one.
  final Mutex _applying = Mutex();
  bool _isClosed = false;

  /// Brings the server up to date with what is lent now. Called when a
  /// connection is up and when the loan changes. Never fails: what could not
  /// be told is told at the next connection.
  Future<void> apply() => _applying.run(() async {
    if (_isClosed) return;
    final loan = _loans.toHermes(_machineId);
    _shell.bridge = loan?.shell;
    try {
      await _applyData(loan);
    } on Object catch (error) {
      _log.info('The server was not told what is shared: ${error.runtimeType}');
    }
  });

  Future<void> _applyData(HermesLoan? loan) async {
    if (loan == null) {
      _onWarning(null);
      return _withdraw();
    }
    await _lookForPlugin(loan);
    var access = _access;
    // Another journal means another loan; its requests are not this one's.
    if (access != null && !identical(_lentWith, loan.journal)) {
      await access.close();
      access = null;
    }
    if (access == null) {
      if (loan.sharing.isEmpty) return;
      final (id, token) = await _identity();
      access = _access = DeviceAccessClient(
        api: DeviceRequestsApi(_api.client, deviceId: id, deviceToken: token),
        capabilities: _CountedCapabilities(loan.capabilities, this),
        journal: loan.journal,
        clock: _clock,
      );
      _lentWith = loan.journal;
      access.watch(_connection);
    }
    for (final profile in access.sharing.keys.toList()) {
      if (!loan.sharing.containsKey(profile)) await access.withdraw(profile);
    }
    for (final MapEntry(:key, :value) in loan.sharing.entries) {
      await access.share(key, value);
    }
    // Not waited for: a request can wait for the user, and taking the loan back
    // must not wait for that.
    if (_connection.state is HermesConnected) unawaited(look());
  }

  /// Without the plugin, everything else would fail without a word.
  Future<void> _lookForPlugin(HermesLoan loan) async {
    if (loan.sharing.values.every((sharing) => sharing.grants.isEmpty)) {
      return _onWarning(null);
    }
    if (_connection.state is! HermesConnected) return;
    try {
      final setup = await DeviceRequestsApi.setup(_api.client);
      if (_isClosed) return;
      _onWarning(
        setup == null
            ? const Trouble(TroubleKind.unsupported, missing: _plugin)
            : null,
      );
    } on Exception catch (error) {
      _log.info('Could not look for the plugin: ${error.runtimeType}');
    }
  }

  /// Looks for requests of the agents, as when the app comes to the screen.
  Future<void> look() async {
    try {
      await _access?.claimNow();
    } on Object catch (error) {
      _log.info('Could not look for requests: ${error.runtimeType}');
    }
  }

  /// Takes everything back, for a loan that ended and before signing out.
  Future<void> _withdraw() async {
    final access = _access;
    if (access == null) return;
    for (final profile in access.sharing.keys.toList()) {
      await access.withdraw(profile);
    }
    await access.close();
    _access = null;
  }

  Future<void> withdrawAll() => _applying.run(() async {
    _shell.bridge = null;
    try {
      await _withdraw();
    } on Object catch (error) {
      _log.warning('The server was not told: ${error.runtimeType}');
    }
  });

  /// Names this phone towards one server. The token proves that a request for
  /// its data comes from where it was registered.
  Future<(String, String)> _identity() async {
    final stored = await _keys.read(_keyName);
    if (stored != null) {
      final json = asJsonMap(jsonDecode(stored));
      if ((json?.text('id'), json?.text('token')) case (
        final id?,
        final token?,
      )) {
        return (id, token);
      }
    }
    final id = newUuid();
    final token = '${newUuidHex()}${newUuidHex()}';
    await _keys.write(_keyName, jsonEncode({'id': id, 'token': token}));
    return (id, token);
  }

  Future<void> close() async {
    _isClosed = true;
    await _changes.cancel();
    await _access?.close();
    _access = null;
    await _shell.close();
  }
}

/// Tells the lending how many requests are being carried out.
final class _CountedCapabilities implements DeviceCapabilities {
  _CountedCapabilities(this._inner, this._lending);

  final DeviceCapabilities _inner;
  final Lending _lending;

  @override
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  }) async {
    _lending
      .._requests += 1
      .._onActivity();
    try {
      return await _inner.execute(operation, sharing, cancel, begin: begin);
    } finally {
      _lending
        .._requests -= 1
        .._onActivity();
    }
  }
}
