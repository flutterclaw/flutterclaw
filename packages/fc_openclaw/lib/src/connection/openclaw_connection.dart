import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../identity/client_identity.dart';
import '../identity/device_identity.dart';
import '../identity/secret_store.dart';
import '../models/hello.dart';
import '../wire/errors.dart';
import '../wire/timers.dart';
import 'address_rotation.dart';
import 'connect_attempt.dart';
import 'connect_policy.dart';
import 'connection_config.dart';
import 'connection_status.dart';
import 'connector.dart';
import 'credentials.dart';
import 'gateway_link.dart';
import 'handshake.dart';
import 'profile.dart';
import 'retry_schedule.dart';
import 'session_tokens.dart';
import 'sign_in.dart';
import 'wake_gate.dart';

final _log = Logger('openclaw.connection');

/// A connection to one gateway in one role that keeps itself alive.
///
/// It connects, signs in, stores the tokens it is given, notices silence and
/// lost events, and connects again with random, growing delays. What a person
/// has to solve is reported as [ConnectionBlocked].
///
/// The gateway replays nothing. Every [ConnectionReady] therefore means: load
/// again what you show.
final class OpenClawConnection {
  OpenClawConnection({
    required this.target,
    required this.identity,
    required this.client,
    required this._profile,
    required DeviceTokenStore tokens,
    GatewayCredential? credential,
    this._connector = connectToGateway,
    this._clock = const SystemClock(),
    this._timers = systemTimer,
    this.timings = const ConnectionTimings(),
    Random? random,
  }) : _schedule = RetrySchedule(timings, _clock, random),
       _addresses = AddressRotation(target.addresses),
       _gate = WakeGate(_timers),
       _signIn = SignIn(
         SessionTokens(
           tokens,
           gatewayId: target.id,
           deviceId: identity.deviceId,
           role: _profile.role,
         ),
         credential,
       );

  final GatewayTarget target;
  final DeviceIdentity identity;
  final ClientIdentity client;
  final ConnectionTimings timings;
  final SignIn _signIn;
  final WakeGate _gate;
  final SocketConnector _connector;
  final Clock _clock;
  final TimerFactory _timers;
  final RetrySchedule _schedule;
  final AddressRotation _addresses;
  final StreamController<ConnectionStatus> _statuses =
      StreamController.broadcast();
  final StreamController<LinkEvent> _events = StreamController.broadcast();

  ConnectProfile _profile;
  ConnectionStatus _status = const ConnectionIdle();
  Future<void>? _running;
  Future<void>? _closing;
  bool _online = true;
  bool _suspended = false;

  GatewayLink? _link;
  CancelToken? _attempt;

  /// Whether the attempt that is under way must end once it has succeeded.
  bool _isOutdated = false;
  int _epoch = 0;
  Duration _gatewayLead = Duration.zero;

  ConnectProfile get profile => _profile;
  ConnectionStatus get status => _status;

  /// Every change of [status]. Does not repeat the current one.
  Stream<ConnectionStatus> get statusChanges => _statuses.stream;

  /// What the gateway announces, without ticks and challenges.
  Stream<LinkEvent> get events => _events.stream;

  /// The welcome of the current connection, or null while there is none.
  GatewayHello? get hello => switch (_status) {
    ConnectionReady(:final hello) => hello,
    _ => null,
  };

  /// Number of the current or last connection; see [ConnectionReady.epoch].
  int get epoch => _epoch;

  /// The time on the gateway's clock. Compare the times it names with this one:
  /// the clock of either side may be wrong.
  DateTime get gatewayTime => _clock.now().add(_gatewayLead);

  bool get _closed => _closing != null;

  /// Starts connecting and stays at it until [close].
  void start() {
    if (_closed) throw StateError('The connection is closed');
    _running ??= _run();
  }

  /// Tries again at once, for a button the user pressed. Does nothing while
  /// connected.
  void retryNow() {
    if (_link != null) return;
    _schedule.restart();
    _gate.poke();
  }

  /// Replaces what the user signs in with, and tries again.
  void useCredential(GatewayCredential credential) {
    _signIn.use(credential);
    _attempt?.cancel('credential changed');
    _gate.poke();
  }

  /// Changes scopes or what the node offers. The gateway only learns this when
  /// connecting, so an open connection starts over.
  void useProfile(ConnectProfile profile) {
    if (profile.role != _profile.role) {
      throw ArgumentError.value(profile.role, 'role', 'cannot change');
    }
    _profile = profile;
    if (_attempt == null && !_isBlockedByProfile) return;
    _breakOff('profile changed');
    _gate.poke();
  }

  /// Reports a change of the phone's network. Without one nothing is tried,
  /// unless the gateway runs on this phone. An open connection is checked
  /// rather than dropped, since a phone often keeps an old network for a while.
  void networkChanged({required bool online}) {
    _online = online;
    if (!online) {
      if (_status is ConnectionWaiting) _gate.poke();
      return;
    }
    _schedule.reset();
    if (_link case final link?) {
      unawaited(_probe(link));
    } else if (_status is! ConnectionBlocked || _mayRetryUnasked) {
      if (!_isSpendingSetupCode) _attempt?.cancel('network changed');
      _gate.poke();
    }
  }

  /// Closes the connection until [resume], for an app in the background that
  /// should not keep the radio awake. A problem that needs a person stays
  /// visible in [status].
  void suspend() {
    if (_suspended) return;
    _suspended = true;
    _breakOff('suspended');
    if (!_isStuck) _gate.poke();
  }

  /// Ends [suspend], and is also good to call whenever the user returns to the
  /// app: the process may have been frozen without a call to [suspend].
  void resume() {
    final wasSuspended = _suspended;
    _suspended = false;
    if (_link case final link? when !wasSuspended) {
      unawaited(_probe(link));
      return;
    }
    if (_isStuck && !_mayRetryUnasked) return;
    if (!wasSuspended && _attempt != null) return;
    _schedule.restart();
    _gate.poke();
  }

  /// Sends a request and returns the object in its answer; empty if the answer
  /// has none. See [requestValue] for the exceptions.
  Future<JsonMap> request(
    String method, {
    JsonMap? params,
    Duration? timeout,
    CancelToken? cancel,
    int? epoch,
    bool isIdempotent = false,
  }) async =>
      asJsonMap(
        await requestValue(
          method,
          params: params,
          timeout: timeout,
          cancel: cancel,
          epoch: epoch,
          isIdempotent: isIdempotent,
        ),
      ) ??
      const {};

  /// Sends a request and returns its answer, which can be any JSON value.
  ///
  /// With [epoch], it is sent only if that connection is still the current
  /// one. [onAccepted] is for methods that answer twice, and [isIdempotent]
  /// for requests that do no harm when repeated; see [GatewayLink.request].
  ///
  /// A gateway that is still starting refuses for some seconds. That is part
  /// of the wait for the answer and not reported.
  ///
  /// Throws [NotConnected], [GatewayRejected], [GatewayTimeout],
  /// [RequestTooLarge] or [CancelledException].
  Future<Object?> requestValue(
    String method, {
    JsonMap? params,
    Duration? timeout,
    Duration? resultTimeout,
    CancelToken? cancel,
    int? epoch,
    bool isIdempotent = false,
    void Function(JsonMap acknowledgement)? onAccepted,
  }) {
    final link = _link;
    if (link == null || (epoch ?? link.epoch) != link.epoch) {
      return Future.error(const NotConnected(wasSent: false));
    }
    return link.request(
      method,
      params: params,
      timeout: timeout ?? timings.request,
      resultTimeout: resultTimeout,
      cancel: cancel,
      onAccepted: onAccepted,
      untilReady: true,
      isIdempotent: isIdempotent,
    );
  }

  /// Completes with the current welcome, or with that of the next connection.
  /// Throws [ConnectionBlockedException] if a person has to act first and
  /// nobody else can, and [StateError] if the connection is closed.
  Future<GatewayHello> whenReady({CancelToken? cancel}) async {
    GatewayHello? check(ConnectionStatus status) => switch (status) {
      ConnectionReady(:final hello) => hello,
      ConnectionBlocked(:final problem, nextCheckAt: null) =>
        throw ConnectionBlockedException(problem),
      ConnectionIdle() when _closed => throw StateError('Closed'),
      _ => null,
    };
    // The status follows the end of a connection with a short delay.
    final isStale = _status is ConnectionReady && _link == null;
    if (!isStale) {
      if (check(_status) case final hello?) return hello;
    }
    final next = statusChanges
        .map(check)
        .firstWhere((hello) => hello != null)
        .then((hello) => hello!);
    return cancel == null ? next : cancel.race(next);
  }

  /// Ends the connection for good and releases everything.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _attempt?.cancel('closed');
    _gate.poke();
    await _running;
    _setStatus(const ConnectionIdle());
    await _statuses.close();
    await _events.close();
  }

  Future<void> _run() async {
    while (!_closed) {
      _gate.clear();
      if (_suspended || (!_online && !target.isLoopback)) {
        _setStatus(
          ConnectionPaused(
            _suspended ? PauseReason.suspended : PauseReason.offline,
            problem: switch (_status) {
              ConnectionBlocked(:final problem) => problem,
              ConnectionPaused(:final problem) => problem,
              _ => null,
            },
          ),
        );
        await _gate.sleep(null);
        continue;
      }
      final cancel = _attempt = CancelToken();
      _isOutdated = false;
      final end = await _connectAndStay(cancel);
      _attempt = null;
      if (end == null || _gate.isPoked) continue;
      if (!end.isAddressFault) {
        await _follow(nextStepAfter(end));
      } else if (_addresses.failed(end) case final round?) {
        await _afterRound(round, end);
      }
    }
  }

  /// Runs one connection from opening the socket to its end. Returns null only
  /// if [cancel] was cancelled.
  Future<LinkEnd?> _connectAndStay(CancelToken cancel) async {
    _announceOpening();
    final address = _addresses.current;
    if (!address.isSafe) {
      return LinkEnd(
        cause: DisconnectCause.unreachable,
        problem: UnsafeAddress('$address'),
      );
    }
    final ConnectAuth auth;
    try {
      auth = await _signIn.choose(_profile.scopes);
    } on Exception catch (error) {
      _log.severe('Could not read the device token: ${error.runtimeType}');
      return const LinkEnd(
        cause: DisconnectCause.unreachable,
        problem: SecretsUnavailable(),
      );
    }
    final result = await connectOnce(
      url: address.uri,
      tlsFingerprint: target.tlsFingerprint,
      handshake: Handshake(
        identity: identity,
        client: client,
        profile: _profile,
        auth: auth,
      ),
      connector: _connector,
      timings: timings,
      epoch: _epoch + 1,
      onEvent: _events.add,
      clock: _clock,
      timers: _timers,
      cancel: cancel,
    );
    switch (result) {
      case AttemptCancelled():
        return null;
      case AttemptFailed(:final end):
        return end;
      case AttemptSucceeded(:final link, :final hello):
        // Before anything else, as a setup code works only once.
        await _signIn.accepted(hello.auth);
        if (_isOutdated) {
          link.close('outdated', code: 1000);
          return null;
        }
        final close = await _stay(link, hello);
        if (cancel.isCancelled) return null;
        return describeClose(close, auth.kind, wasReady: true);
    }
  }

  Future<LinkClose> _stay(GatewayLink link, GatewayHello hello) async {
    final openedAt = _clock.elapsed();
    if (link.isOpen) {
      _epoch = link.epoch;
      _link = link;
      // Whoever asked for a connection has it. How it ends must be looked at.
      _gate.clear();
      _gatewayLead = link.gatewayLead;
      _addresses.succeeded();
      _schedule.connected();
      _setStatus(ConnectionReady(hello, epoch: _epoch));
      link.activate(hello.policy);
    }
    final close = await link.closed;
    _link = null;
    _schedule.disconnected(lifetime: _clock.elapsed() - openedAt);
    return close;
  }

  void _announceOpening() {
    final previous = _status;
    // Looking whether the phone has been approved must not make a screen
    // flicker between "waiting for approval" and "connecting".
    if (previous is ConnectionBlocked && previous.nextCheckAt != null) return;
    if (previous is ConnectionOpening) return;
    _setStatus(
      ConnectionOpening(
        after: previous is ConnectionWaiting ? previous.cause : null,
      ),
    );
  }

  /// No address of the gateway worked.
  Future<void> _afterRound(RoundResult round, LinkEnd last) async {
    final problem = round.problem;
    if (problem == null) return _follow(nextStepAfter(last));
    // The problem is worth showing, but an address that was only out of reach
    // may come back.
    await _block(problem, wait: round.mayRecover ? _schedule.next() : null);
  }

  Future<void> _follow(NextStep step) async {
    switch (step) {
      case RetryLater():
        final (:cause, :wait) = _schedule.after(step);
        _setStatus(
          ConnectionWaiting(cause: cause, retryAt: _clock.now().add(wait)),
        );
        await _gate.sleep(wait);
      case AskPerson(:final problem, :final retryAfter):
        await _block(problem, wait: retryAfter);
      case WatchPairing(:final problem):
        await _block(problem, wait: _schedule.nextPairingCheck());
      case DropSetupCode(:final otherwise):
        if (!await _signIn.dropSetupCode()) await _block(otherwise);
      case DropDeviceToken(:final otherwise):
        final canPairAgain = await _signIn.dropDeviceToken();
        if (!canPairAgain || otherwise is DeviceRemoved) {
          await _block(otherwise);
        }
      case TryDeviceToken(:final otherwise):
        if (!await _signIn.fallBackToDeviceToken()) await _block(otherwise);
    }
  }

  /// Waits for a person, or for [wait] if the problem may be gone by then.
  Future<void> _block(ConnectProblem problem, {Duration? wait}) async {
    _setStatus(
      ConnectionBlocked(
        problem,
        nextCheckAt: wait == null ? null : _clock.now().add(wait),
      ),
    );
    await _gate.sleep(wait);
  }

  /// Whether the connection waits for a person without looking by itself.
  bool get _isStuck => switch (_status) {
    ConnectionBlocked(nextCheckAt: null) => true,
    _ => false,
  };

  bool get _mayRetryUnasked => switch (_status) {
    ConnectionBlocked(:final problem) => _isStuck && problem.mayPassByItself,
    _ => false,
  };

  /// Whether asking for something else could solve the problem.
  bool get _isBlockedByProfile => switch (_status) {
    ConnectionBlocked(problem: PairingRequired()) => true,
    ConnectionBlocked(problem: CredentialRejected(:final kind)) =>
      kind == CredentialProblem.notEnoughRights,
    _ => false,
  };

  Future<void> _probe(GatewayLink link) => link.probe(
    (hello?.methods.contains('health.ping') ?? false)
        ? 'health.ping'
        : 'health',
    timeout: timings.probe,
  );

  bool get _isSpendingSetupCode =>
      _attempt != null && _link == null && _signIn.spendsSetupCode;

  /// Ends the connection or the attempt to make one, but not before a setup
  /// code has been exchanged for a token.
  void _breakOff(String reason) {
    if (_isSpendingSetupCode) {
      _isOutdated = true;
    } else {
      _attempt?.cancel(reason);
    }
  }

  void _setStatus(ConnectionStatus status) {
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }
}
