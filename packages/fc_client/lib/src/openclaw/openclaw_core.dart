import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/fleet.dart' show SignInWay;
import '../api/live.dart';
import '../api/machine.dart';
import '../api/trouble.dart';
import '../finder/private_sockets.dart';
import '../ports/managed_machine.dart';
import '../ports/outbox.dart';
import 'chat/gateway_files.dart';
import 'openclaw_access.dart';
import 'openclaw_errors.dart';
import 'openclaw_link.dart';
import 'openclaw_secrets.dart';

final _log = Logger('client.openclaw');

/// How the machine reaches its gateway; replaced in tests.
final class OpenClawSetup {
  const OpenClawSetup({
    this.connector = connectSafely,
    this.clock = const SystemClock(),
    this.timers = systemTimer,
    this.timings = const ConnectionTimings(),
    this.random,
    this.httpClient,
  });

  final SocketConnector connector;
  final Clock clock;
  final TimerFactory timers;
  final ConnectionTimings timings;
  final Random? random;
  final HttpClient Function()? httpClient;
}

/// The connection of one machine and what everything else of it shares.
final class OpenClawCore {
  OpenClawCore(this.record, this.context, this.setup)
    : secrets = OpenClawSecrets(context.keys, record.keyId),
      _name = record.name {
    final remembered = context.memory.fact(record.id, 'info');
    info = LiveValue(
      MachineInfo(
        name: _name ?? remembered?.text('name') ?? _hostOf(record.address),
        version: remembered?.text('version'),
        abilities: {
          for (final name in remembered?.strings('abilities') ?? const [])
            ?Ability.values.asNameMap()[name],
        },
        maxUploadBytes: remembered?.integer('maxUploadBytes'),
        address: record.address,
        signInWays: const [SignInWay.key, SignInWay.approval],
      ),
    );
    media = GatewayMedia(_mediaAccess, httpClient: setup.httpClient);
  }

  final MachineRecord record;
  final MachineContext context;
  final OpenClawSetup setup;
  final OpenClawSecrets secrets;
  String? _name;

  final LiveValue<MachineLink> link = LiveValue(const LinkResting());
  late final LiveValue<MachineInfo> info;
  late final GatewayMedia media;

  OpenClawOperator? _gateway;
  StreamSubscription<ConnectionStatus>? _status;
  final List<void Function(OpenClawOperator?)> _bindings = [];
  Future<void>? _opening;
  bool _isAwake = false;
  bool _isForeground = true;
  bool _isOnline = true;
  bool _isClosed = false;

  /// Whether somebody signs in at this moment. The connection can be up before
  /// the key that opened it is stored, so nobody may read the key until then.
  final LiveValue<bool> isSigningIn = LiveValue(false);

  /// Who is asked before the connection may rest.
  bool Function() isBusy = () => false;

  String get id => record.id;

  OpenClawOperator? get gateway => _gateway;

  OpenClawConnection? get connection => _gateway?.connection;

  bool get isReady => connection?.status is ConnectionReady;

  bool get isClosed => _isClosed;

  /// The gateway to ask now. Throws a [Trouble] when there is no connection.
  OpenClawOperator get reachable {
    final gateway = _gateway;
    if (gateway != null && isReady) return gateway;
    throw switch (link.value) {
      LinkBlocked(:final trouble) => trouble,
      _ => const Trouble(TroubleKind.unreachable),
    };
  }

  /// Runs [call] against the gateway and turns its failures into [Trouble]s.
  Future<T> ask<T>(Future<T> Function(OpenClawOperator gateway) call) async {
    final gateway = reachable;
    try {
      return await call(gateway);
    } on Exception catch (error) {
      throw openClawTrouble(error);
    }
  }

  /// Calls [binding] with the gateway there is, and again whenever it is
  /// replaced. Returns how to stop that.
  void Function() onGateway(void Function(OpenClawOperator?) binding) {
    _bindings.add(binding);
    binding(_gateway);
    return () => _bindings.remove(binding);
  }

  set name(String value) {
    _name = value.trim().isEmpty ? null : value.trim();
    _updateInfo(connection?.hello);
  }

  void wake() {
    if (_isClosed) return;
    _isAwake = true;
    final connection = this.connection;
    if (connection == null) {
      unawaited(_opening ??= _open().whenComplete(() => _opening = null));
    } else {
      connection
        ..resume()
        ..retryNow();
    }
  }

  Future<void> rest() async {
    _isAwake = false;
    await _opening;
    // Woken again meanwhile.
    if (!_isAwake) connection?.suspend();
  }

  void retry() {
    if (connection case final connection?) {
      _isAwake = true;
      connection
        ..resume()
        ..retryNow();
    } else {
      wake();
    }
  }

  void networkChanged({required bool isOnline}) {
    _isOnline = isOnline;
    connection?.networkChanged(online: isOnline);
  }

  set isForeground(bool value) {
    final returned = value && !_isForeground;
    _isForeground = value;
    if (returned && _isAwake) connection?.retryNow();
  }

  Future<void> _open() async {
    try {
      if (!await secrets.isSignedIn()) {
        link.value = const LinkBlocked(Trouble(TroubleKind.signInNeeded));
        return;
      }
      final opened = await connect(await secrets.credential());
      if (_isClosed || !_isAwake) {
        await opened.connection.close();
        await opened.close();
        return;
      }
      if (_gateway != null) return;
      adopt(opened);
      opened.connection.start();
    } on Exception catch (error, stack) {
      _log.warning('Opening the connection failed', error.runtimeType, stack);
      link.value = LinkBlocked(openClawTrouble(error));
    }
  }

  /// A connection to the gateway that is not started yet. [addresses] and
  /// [tlsFingerprint] replace what is remembered, during a sign-in.
  Future<OpenClawOperator> connect(
    GatewayCredential? credential, {
    List<String>? addresses,
    String? tlsFingerprint,
  }) async {
    var scopes = fullScopes;
    if (credential is! SharedToken && credential is! SharedPassword) {
      // Asking for more than the pairing gave would need a new approval.
      final identity = await DeviceIdentity.load(secrets);
      final held = await DeviceTokenStore(secrets).read(
        gatewayId: record.keyId,
        deviceId: identity.deviceId,
        role: 'operator',
      );
      scopes =
          OperatorScope.covers(held?.scopes ?? const [], OperatorScope.admin)
          ? fullScopes
          : OperatorScope.chat;
    }
    return OpenClawOperator(
      await newConnection(
        OperatorProfile(scopes: scopes),
        credential,
        addresses: addresses,
        tlsFingerprint: tlsFingerprint,
      ),
      timers: setup.timers,
    );
  }

  /// A connection of this phone in the role of [profile], not started yet.
  Future<OpenClawConnection> newConnection(
    ConnectProfile profile,
    GatewayCredential? credential, {
    List<String>? addresses,
    String? tlsFingerprint,
  }) async {
    final identity = await DeviceIdentity.load(secrets);
    final remembered = await secrets.target();
    final reachableAt = [
      ?GatewayAddress.tryParse(record.address),
      for (final address in addresses ?? remembered.addresses)
        if (address != record.address) ?GatewayAddress.tryParse(address),
    ];
    if (reachableAt.isEmpty) {
      throw const Trouble(TroubleKind.broken, detail: 'No usable address');
    }
    return OpenClawConnection(
      target: GatewayTarget(
        addresses: reachableAt,
        id: record.keyId,
        tlsFingerprint: tlsFingerprint ?? remembered.tlsFingerprint,
      ),
      identity: identity,
      client: _client(),
      profile: profile,
      tokens: DeviceTokenStore(secrets),
      credential: credential,
      connector: setup.connector,
      clock: setup.clock,
      timers: setup.timers,
      timings: setup.timings,
      random: setup.random,
    );
  }

  /// See [MachineInfo.warning].
  set warning(Trouble? warning) =>
      info.value = info.value.copyWith(warning: () => warning);

  ClientIdentity _client() => context.isAndroid
      ? ClientIdentity.android(
          appVersion: context.appVersion,
          deviceName: context.deviceName,
        )
      : ClientIdentity.ios(
          appVersion: context.appVersion,
          deviceName: context.deviceName,
          osVersion: Platform.isIOS ? Platform.operatingSystemVersion : '18',
        );

  /// Makes [gateway] the connection of this machine.
  void adopt(OpenClawOperator gateway) {
    _gateway = gateway;
    if (!_isOnline) gateway.connection.networkChanged(online: false);
    _status = gateway.connection.statusChanges.listen(_onStatus);
    for (final binding in [..._bindings]) {
      binding(gateway);
    }
    _onStatus(gateway.connection.status);
  }

  /// Closes the connection and forgets it.
  Future<void> drop() async {
    final gateway = _gateway;
    if (gateway == null) return;
    _gateway = null;
    await _status?.cancel();
    context.outbox.detach(id);
    for (final binding in [..._bindings]) {
      binding(null);
    }
    await gateway.close();
    await gateway.connection.close();
    link.value = const LinkResting();
  }

  ChatSender? sender;

  bool _isAttached = false;

  void _onStatus(ConnectionStatus status) {
    link.value = openClawLink(status);
    if (status is ConnectionReady) {
      _updateInfo(status.hello);
      if (sender case final sender?) {
        _isAttached = true;
        context.outbox.attach(id, sender);
      }
    } else if (_isAttached) {
      _isAttached = false;
      context.outbox.detach(id);
    }
  }

  void _updateInfo(GatewayHello? hello) {
    final old = info.value;
    final name = _name ?? _hostOf(record.address);
    final next = old.copyWith(
      name: name,
      version: hello?.server.version,
      abilities: hello == null ? null : openClawAbilities(hello),
      maxUploadBytes: hello?.policy.maxAttachmentBytes,
    );
    info.value = next;
    if (hello != null) {
      context.memory.setFact(
        id,
        'info',
        withoutNulls({
          'name': name,
          'version': next.version,
          'abilities': [for (final a in next.abilities) a.name],
          'maxUploadBytes': next.maxUploadBytes,
        }),
      );
    }
  }

  Future<MediaAccess> _mediaAccess() async {
    final connection = this.connection;
    final hello = connection?.hello;
    final address = GatewayAddress.tryParse(record.address);
    if (address == null) {
      throw const Trouble(TroubleKind.broken, detail: 'No usable address');
    }
    final credential = await secrets.credential();
    var bearer = switch (credential) {
      SharedToken(:final token) => token,
      SharedPassword(:final password) => password,
      _ => null,
    };
    if (bearer == null) {
      final identity = await DeviceIdentity.load(secrets);
      bearer = (await DeviceTokenStore(secrets).read(
        gatewayId: record.keyId,
        deviceId: identity.deviceId,
        role: 'operator',
      ))?.value;
    }
    bearer ??= hello?.auth.deviceToken?.token;
    return (
      base: GatewayMedia.httpBase(address.uri),
      bearer: bearer,
      isPinned: (await secrets.target()).tlsFingerprint != null,
    );
  }

  static String _hostOf(String address) =>
      Uri.tryParse(address)?.host ?? 'OpenClaw';

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _isAwake = false;
    await _opening;
    await drop();
    link.close();
    info.close();
    isSigningIn.close();
  }
}
