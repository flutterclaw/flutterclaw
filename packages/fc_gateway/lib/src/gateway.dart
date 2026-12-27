import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'api/api_server_module.dart';
import 'auth/authenticator.dart';
import 'auth/client_record.dart';
import 'auth/client_store.dart';
import 'auth/setup_codes.dart';
import 'auth/sign_in.dart';
import 'auth/ticket_office.dart';
import 'context.dart';
import 'hermes/hermes_module.dart';
import 'live_connections.dart';
import 'openclaw/openclaw_module.dart';
import 'server/guards.dart';
import 'server/http_listener.dart';
import 'server/module.dart';
import 'server/network.dart';
import 'server/request.dart';
import 'settings.dart';

final Logger _log = Logger('fc.gateway');

/// What one port is for.
enum GatewayPort { hermes, openClaw, apiServer }

/// State of one port.
@immutable
final class PortStatus {
  const PortStatus({
    required this.use,
    required this.port,
    this.addresses = const [],
    this.problem,
  });

  final GatewayPort use;
  final int port;

  /// Addresses it answers on.
  final List<String> addresses;

  /// Why it does not work, in English and safe to show; null when it does.
  final String? problem;

  bool get isListening => addresses.isNotEmpty;
}

/// What the settings screen shows.
@immutable
final class GatewayStatus {
  const GatewayStatus({
    this.reach = GatewayReach.off,
    this.ports = const [],
    this.networks = const [],
  });

  final GatewayReach reach;
  final List<PortStatus> ports;

  /// Where other machines can reach the phone, best first. Empty unless
  /// [reach] is [GatewayReach.network] and the phone is on a network.
  final List<LocalAddress> networks;
}

/// Lets clients talk to the agent on this phone.
///
/// The app itself is a client too, through [connectApp] and [callFromApp]. What
/// others can use is decided by the settings, and the gateway follows them while
/// it runs.
final class ClawGateway {
  ClawGateway({
    required ClawRuntime runtime,
    required ClientStore clients,
    this._network = const SystemNetworks(),
    Clock clock = const SystemClock(),
  }) : _runtime = runtime {
    final tickets = TicketOffice(clock);
    context = GatewayContext(
      runtime: runtime,
      clients: clients,
      auth: Authenticator(clients, tickets, AttemptLimiter(clock)),
      tickets: tickets,
      signIns: SignInBroker(clients, clock: clock),
      setupCodes: SetupCodeDesk(clock: clock),
      connections: LiveConnections(),
      clock: clock,
      settings: () => _settings,
    );
    _hermes = HermesModule(context);
    _openClaw = OpenClawModule(context);
    _apiServer = ApiServerModule(context);
  }

  final ClawRuntime _runtime;
  final NetworkView _network;

  /// Clients, sign-in requests, setup codes and open connections, for the
  /// settings screens.
  late final GatewayContext context;
  late final HermesModule _hermes;
  late final OpenClawModule _openClaw;
  late final ApiServerModule _apiServer;

  final Map<GatewayPort, HttpListener> _listeners = {};
  final Mutex _changing = Mutex();
  final StreamController<GatewayStatus> _changes = StreamController.broadcast();
  final List<StreamSubscription<void>> _subscriptions = [];
  GatewaySettings _settings = const GatewaySettings(reach: GatewayReach.off);
  GatewayStatus _status = const GatewayStatus();
  bool _closed = false;

  GatewayStatus get status => _status;

  Stream<GatewayStatus> get changes => _changes.stream;

  /// Opens the ports the settings ask for and follows the settings from then
  /// on. A port that cannot be opened is reported in [status], not thrown.
  Future<void> start() async {
    _subscriptions
      ..add(
        _runtime.events.listen((event) {
          if (event is CatalogChanged && event.catalog == Catalog.config) {
            unawaited(_follow());
          }
        }),
      )
      ..add(
        context.clients.revoked.listen((event) {
          context.tickets.voidAllOf(event.client.id);
          context.connections.signOut(event.client.id);
        }),
      );
    await _follow();
  }

  /// A connection for the app's own user interface. It speaks the protocol of
  /// Hermes, with the permissions of the owner.
  MessageSocket connectApp() {
    final pair = MessageSocketPair();
    _hermes.serve(pair.server, Caller.app);
    return pair.client;
  }

  /// Runs an HTTP request of the app without a network.
  Future<HttpReply> callFromApp(HttpCall call) async =>
      await _hermes.handle(GatewayRequest.fromCall(call)) ??
      HttpReply.json(const {'detail': 'Not found'}, status: 404);

  /// The phone joined or left a network.
  Future<void> networkChanged() => _changing.run(_listen);

  /// The app is back on the screen. iOS takes the ports of a suspended app away
  /// without telling it, so they are checked.
  Future<void> resumed() => _changing.run(() async {
    for (final listener in _listeners.values) {
      if (listener.boundPort != null && !await listener.isAlive()) {
        await listener.rebind();
      }
    }
    await _listen();
  });

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _changing.run(() async {
      await Future.wait([
        _hermes.close(),
        _openClaw.close(),
        _apiServer.close(),
      ]);
      for (final listener in _listeners.values) {
        await listener.close();
      }
      _listeners.clear();
    });
    context.signIns.close();
    context.setupCodes.close();
    context.connections.close();
    await context.clients.close();
    await _changes.close();
  }

  Future<void> _follow() => _changing.run(() async {
    if (_closed) return;
    final wanted = GatewaySettings.of(_runtime.config);
    if (wanted == _settings) return;
    _settings = wanted;
    // Names and origins are part of a listener, so it is made anew. Open
    // connections are not affected.
    final hosts = HostRule(extra: wanted.allowedHosts);
    final origins = OriginRule(extra: wanted.allowedOrigins);
    for (final use in GatewayPort.values) {
      final port = _portOf(use);
      final listener = _listeners[use];
      if (listener != null) {
        if (listener.port == port &&
            listener.hosts.isSameAs(hosts) &&
            listener.origins.isSameAs(origins)) {
          continue;
        }
        _listeners.remove(use);
        await listener.close();
      }
      if (port == null) continue;
      _listeners[use] = HttpListener(
        name: use.name,
        port: port,
        modules: _modulesOf(use),
        hosts: hosts,
        origins: origins,
      );
    }
    if (wanted.reach != GatewayReach.network) {
      context.connections.dropRemote();
    }
    await _listen();
  });

  int? _portOf(GatewayPort use) => switch (use) {
    _ when _settings.reach == GatewayReach.off => null,
    GatewayPort.hermes => _settings.port,
    GatewayPort.openClaw => _settings.openClawPort,
    GatewayPort.apiServer => _settings.apiServerPort,
  };

  /// The same path means different things to these protocols, so none shares a
  /// port with another.
  List<GatewayModule> _modulesOf(GatewayPort use) => [
    switch (use) {
      GatewayPort.hermes => _hermes,
      GatewayPort.openClaw => _openClaw,
      GatewayPort.apiServer => _apiServer,
    },
  ];

  /// Answers on the addresses the phone has now.
  Future<void> _listen() async {
    if (_closed) return;
    final reach = _settings.reach;
    var networks = const <LocalAddress>[];
    if (reach == GatewayReach.network) {
      try {
        networks = await _network.addresses();
      } on Object catch (error) {
        _log.warning('Cannot list the networks: $error');
      }
    }
    final wanted = [
      if (reach != GatewayReach.off) ...[
        InternetAddress.loopbackIPv4,
        InternetAddress.loopbackIPv6,
      ],
      for (final network in networks) network.address,
    ];
    final ports = <PortStatus>[];
    for (final MapEntry(key: use, value: listener) in _listeners.entries) {
      final failures = await listener.listenOn(wanted);
      // Many phones have no IPv6 loopback; nobody misses it.
      failures.removeWhere(
        (address, _) =>
            address.isLoopback && address.type == InternetAddressType.IPv6,
      );
      if (failures.isNotEmpty) _log.warning('${use.name}: $failures');
      ports.add(
        PortStatus(
          use: use,
          port: listener.boundPort ?? listener.port,
          addresses: [
            for (final address in listener.addresses) address.address,
          ],
          problem: failures.isEmpty
              ? null
              : _explain(failures.values.first, listener.port),
        ),
      );
    }
    _status = GatewayStatus(
      reach: reach,
      ports: List.unmodifiable(ports),
      networks: List.unmodifiable(networks),
    );
    if (!_changes.isClosed) _changes.add(_status);
  }

  static String _explain(SocketException error, int port) {
    final code = error.osError?.errorCode;
    final message = error.osError?.message ?? error.message;
    // EADDRINUSE on Linux and on Apple systems; and what Dart says when this
    // same process has the port.
    if (code == 98 || code == 48 || message.contains('shared flag')) {
      return 'Port $port is already in use';
    }
    // EPERM and EACCES.
    if (code == 1 || code == 13) {
      return 'The system does not allow using port $port';
    }
    return message;
  }
}
