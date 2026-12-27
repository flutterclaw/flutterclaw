import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../wire/events/event.dart';
import '../wire/frame.dart';
import '../wire/server_info.dart';
import '../wire/values/session.dart';
import 'client_identity.dart';
import 'device_port.dart';
import 'failure.dart';
import 'gateway_link.dart';
import 'heartbeat.dart';
import 'open_session.dart';
import 'reconnect_policy.dart';
import 'server_request.dart';
import 'session_sync.dart';
import 'state.dart';

part 'connection_calls.dart';
part 'connection_life.dart';
part 'connection_requests.dart';
part 'connection_sync.dart';

/// Opens a socket to a server. Throws a [HermesFailure] that says why not.
///
/// For a remote server this is `HermesRemote.dial`; for the gateway on this
/// phone it returns one end of an in-memory pair.
typedef HermesDial = Future<MessageSocket> Function(CancelToken cancel);

/// A lasting connection to one Hermes server.
///
/// It connects, greets, keeps alive, reconnects and repairs. The app opens
/// sessions and listens to [frames], where every session is an unbroken story:
/// a snapshot first, then each event once and in order, whatever happened to
/// the network in between.
final class HermesConnection {
  HermesConnection({
    required this._dial,
    required this.identity,
    this.device,
    Set<String> handledRequests = defaultHandledRequests,
    this.needsNetwork = true,
    this._clock = const SystemClock(),
    ReconnectPolicy? reconnect,
    Logger? logger,
  }) : _policy = reconnect ?? ReconnectPolicy(),
       _requests = ServerRequestDesk(handledMethods: handledRequests),
       _log = logger ?? Logger('fc.hermes') {
    _sessions = OpenSessions(emit: _frames.add, onLost: _resync);
    _heartbeat = Heartbeat(
      ping: () => _link?.ping(),
      onDead: () => _dropLink('No sign of life'),
      clock: _clock,
    );
  }

  /// Requests that a chat app can show.
  static const Set<String> defaultHandledRequests = {
    'approval',
    'clarify',
    'sudo',
    'secret',
  };

  /// How long a connection that may be stale gets to prove that it is not.
  static const Duration probeTimeout = Duration(seconds: 5);

  /// A sign-in that carried a connection this long was accepted, so a later
  /// refusal deserves another try with a new ticket.
  static const Duration _provenAfter = Duration(seconds: 5);

  final HermesClientIdentity identity;
  final DevicePort? device;

  /// False for a server on this phone, which does not care about networks.
  final bool needsNetwork;

  final HermesDial _dial;
  final Clock _clock;
  final ReconnectPolicy _policy;
  final ServerRequestDesk _requests;
  final Logger _log;
  late final OpenSessions _sessions;
  late final Heartbeat _heartbeat;
  final StreamController<HermesFrame> _frames = StreamController.broadcast();
  final StreamController<HermesConnectionState> _states =
      StreamController.broadcast();

  HermesConnectionState _state = const HermesDisconnected();
  HermesReady? _ready;
  HermesServerFeatures _features = const HermesServerFeatures();
  GatewayLink? _link;

  /// Cancelled when the current attempt or connection is given up.
  CancelToken? _life;
  Timer? _retry;

  /// Requests that arrive while the greeting is still being answered.
  List<void Function()> _early = [];
  HermesFailure? _lastFailure;
  Duration _openedAt = Duration.zero;
  bool _wanted = false;
  bool _online = true;
  bool _attentive = true;
  bool _retriedSignedOut = false;

  /// The session on screen. It is brought up to date first.
  String? focusedSession;

  HermesConnectionState get state => _state;

  /// Changes of [state]. Does not repeat the current one to new listeners.
  Stream<HermesConnectionState> get states => _states.stream;

  /// Every event, in order. Events of sessions opened here come complete and
  /// once; events of other sessions as the server sends them.
  Stream<HermesFrame> get frames => _frames.stream;

  /// Requests that wait for the user. A [SessionRequestEvent] in [frames] says
  /// where in the course of a session one came.
  Stream<ServerRequest> get serverRequests => _requests.added;

  List<ServerRequest> get openServerRequests => _requests.open;

  /// What the server announced; null before the first connection. Kept while
  /// disconnected, so that the UI does not flicker.
  HermesReady? get ready => _ready;

  HermesServerFeatures get features => _features;

  /// The server speaks the current protocol. See [HermesReady.isCanonical].
  bool get isCanonical => _ready?.isCanonical ?? false;

  /// Whether to watch the connection closely: while a chat is on screen or a
  /// turn runs. Otherwise nothing is sent while nothing happens.
  bool get isAttentive => _attentive;

  set isAttentive(bool value) {
    if (_attentive == value) return;
    _attentive = value;
    if (!value) {
      _heartbeat.stop();
    } else if (_link != null) {
      unawaited(_verify());
      _startHeartbeat();
    }
  }

  /// In the background retries are minutes apart.
  bool get isForeground => _policy.isForeground;

  set isForeground(bool value) {
    if (_policy.isForeground == value) return;
    _policy.isForeground = value;
    if (value && _state is HermesRetrying) retryNow();
  }

  /// Connects and stays connected.
  void start() {
    if (_state is HermesClosed || _wanted) return;
    _wanted = true;
    _connect();
  }

  /// Closes the socket and stops trying, for example in the background with
  /// nothing running. [start] continues where this left off.
  Future<void> suspend() async {
    if (!_wanted) return;
    _wanted = false;
    final link = _abandon('Suspended');
    _setState(const HermesDisconnected());
    await link?.close();
  }

  /// Tries at once: the user asked for it, or has signed in again.
  void retryNow() {
    if (!_wanted || _link != null || _state is HermesConnecting) return;
    _policy.reset();
    _connect();
  }

  /// Reports what the system says about the network. Call it also when one
  /// network replaces another.
  void networkChanged({required bool isOnline}) {
    _online = isOnline;
    if (!_wanted || !needsNetwork) return;
    if (!isOnline) {
      if (_link != null) return;
      _abandon('Offline');
      _setState(const HermesWaitingForNetwork());
    } else if (_link != null) {
      // The socket may belong to a network that is gone.
      unawaited(_verify());
    } else {
      // An attempt in progress may use the old network as well.
      _abandon('The network changed');
      _policy.reset();
      _connect();
    }
  }

  Future<void> close() async {
    if (_state is HermesClosed) return;
    _wanted = false;
    final link = _abandon('Closed');
    _setState(const HermesClosed());
    _sessions.close();
    await _requests.close();
    await link?.close();
    await _frames.close();
    await _states.close();
  }

  /// Completes when connected. Throws [HermesFailure] when the user is needed
  /// first, and [CancelledException] when [cancel] fires or the connection is
  /// closed.
  Future<void> whenConnected({CancelToken? cancel}) async {
    if (_state is HermesConnected) return;
    final done = Completer<void>();
    void check(HermesConnectionState state) {
      if (done.isCompleted) return;
      switch (state) {
        case HermesConnected():
          done.complete();
        case HermesBlocked(:final failure):
          done.completeError(failure);
        case HermesClosed():
          done.completeError(const CancelledException('Closed'));
        default:
      }
    }

    final subscription = states.listen(check);
    try {
      check(_state);
      await (cancel?.race(done.future) ?? done.future);
    } finally {
      done.future.ignore();
      await subscription.cancel();
    }
  }
}
