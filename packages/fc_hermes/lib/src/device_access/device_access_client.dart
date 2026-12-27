import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/api_client.dart';
import '../connection/failure.dart';
import '../connection/hermes_connection.dart';
import '../connection/state.dart';
import '../unsupported.dart';
import '../wire/events/event.dart';
import '../wire/frame.dart';
import 'device_capabilities.dart';
import 'device_journal.dart';
import 'device_requests_api.dart';
import 'request_runner.dart';
import 'sharing.dart';

/// Lets the agents of one server use what the user shares from this phone.
///
/// The server has no way to call the phone. It announces the use of a tool on
/// the socket, so that is when this fetches the requests; otherwise it is
/// silent. Requests from chats this app does not follow wait until the next
/// [claimNow], which the app calls when it comes to the foreground or is woken
/// by a push.
final class DeviceAccessClient {
  DeviceAccessClient({
    required this._api,
    required DeviceCapabilities capabilities,
    required DeviceJournal journal,
    Map<String, DeviceSharing> sharing = const {},
    Clock clock = const SystemClock(),
    RetryBackoff? retry,
    Logger? logger,
  }) : _sharing = {...sharing},
       _log = logger ?? Logger('fc.hermes.device_access'),
       _runner = RequestRunner(
         api: _api,
         capabilities: capabilities,
         journal: journal,
         clock: clock,
         retry: retry,
         logger: logger,
       );

  /// When to look for the request of a tool that has started. The server
  /// announces the tool before it stores the request, and waits 20 seconds
  /// for the answer.
  static const List<Duration> _looks = [
    Duration(milliseconds: 50),
    Duration(milliseconds: 100),
    Duration(milliseconds: 150),
    Duration(milliseconds: 300),
    Duration(milliseconds: 600),
    Duration(milliseconds: 1200),
    Duration(seconds: 3),
    Duration(seconds: 5),
    Duration(seconds: 8),
  ];

  /// Against a server that gives out the same requests again and again.
  static const int _maxRounds = 16;

  /// Tools of the plugin that never reach the phone.
  static const Set<String> _serverSideTools = {
    'mobile_devices',
    'mobile_request_result',
  };

  final DeviceRequestsApi _api;
  final Map<String, DeviceSharing> _sharing;
  final RequestRunner _runner;
  final Logger _log;
  final Map<String, CancelToken> _expected = {};

  /// The latest decision about each profile. An older one that is still being
  /// told to the server must not come into force after it.
  final Map<String, Object> _decisions = {};
  final Mutex _registering = Mutex();
  final CancelToken _life = CancelToken();
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Future<_Claimed>? _claiming;
  bool _claimAgain = false;

  /// What is in force, by profile.
  Map<String, DeviceSharing> get sharing => Map.unmodifiable(_sharing);

  /// Shares with the agent [profile], or changes what it gets. Requests for
  /// what is no longer shared are cancelled on both sides.
  ///
  /// The agent notices new tools after up to half a minute.
  Future<void> share(String profile, DeviceSharing sharing) async {
    final decision = _decisions[profile] = Object();
    bool isLatest() => identical(_decisions[profile], decision);
    // Less is in force at once, more only when the server knows it.
    if (_sharing[profile] case final DeviceSharing before) {
      _enforce(profile, before.limitedTo(sharing));
    }
    await _registering.run(() async {
      if (!isLatest()) return;
      await _api.register(sharing, profile: profile);
      if (isLatest()) _enforce(profile, sharing);
    });
  }

  /// Takes everything back from the agent [profile].
  ///
  /// The phone stops answering even if the server cannot be told; the error
  /// says so, and the call should be repeated later.
  Future<void> withdraw(String profile) async {
    final nothing = DeviceSharing(
      deviceName: _sharing[profile]?.deviceName ?? 'Phone',
    );
    final decision = _decisions[profile] = Object();
    _enforce(profile, nothing);
    await _registering.run(() async {
      if (!identical(_decisions[profile], decision)) return;
      await _api.register(nothing, profile: profile);
    });
  }

  void _enforce(String profile, DeviceSharing sharing) {
    final grants = sharing.effectiveGrants;
    if (grants.isEmpty) {
      _sharing.remove(profile);
    } else {
      _sharing[profile] = sharing;
    }
    _runner.restrict(profile, grants);
  }

  /// Watches a connection for tools that need the phone.
  void watch(HermesConnection connection) {
    _subscriptions
      ..add(connection.frames.listen(_onFrame))
      ..add(
        connection.states.listen((state) {
          if (state is HermesConnected) _claimInBackground();
        }),
      );
    if (connection.state is HermesConnected) _claimInBackground();
  }

  /// Fetches and answers everything that waits. Returns the number of
  /// requests, after the last one has been answered.
  ///
  /// If the server cannot be asked for some agent, throws why (a
  /// [HermesFailure], [HermesApiError] or [HermesUnsupported]) once the
  /// requests of the others have been answered.
  Future<int> claimNow() async {
    final claimed = await _claim();
    await Future.wait(claimed.answers);
    if (claimed.failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
    return claimed.answers.length;
  }

  /// Fetches everything that waits. Never fails.
  Future<_Claimed> _claim() {
    if (_life.isCancelled || _sharing.isEmpty) return Future.value(_Claimed());
    if (_claiming case final running?) {
      // What arrives now may be too late for the round in progress.
      _claimAgain = true;
      return running;
    }
    return _claiming = _claimAll().whenComplete(() => _claiming = null);
  }

  Future<_Claimed> _claimAll() async {
    final claimed = _Claimed();
    do {
      _claimAgain = false;
      for (final profile in _sharing.keys.toList()) {
        try {
          for (var round = 0; round < _maxRounds; round++) {
            if (!await _claimFrom(profile, claimed.answers)) break;
          }
        } on HermesFailure catch (failure, stack) {
          claimed.failure ??= (failure, stack);
          _log.info('Could not ask for device requests: $failure');
          // The next profile is on the same server.
          return claimed;
        } on Exception catch (error, stack) {
          claimed.failure ??= (error, stack);
          _log.warning('Device requests were refused: $error');
        }
      }
    } while (_claimAgain && !_life.isCancelled);
    return claimed;
  }

  /// Returns true if there may be more.
  Future<bool> _claimFrom(String profile, List<Future<void>> answers) async {
    if (_sharing[profile] == null || _life.isCancelled) return false;
    List<ClaimedRequest> claimed;
    try {
      claimed = await _api.claim(profile: profile);
    } on DeviceNotPaired {
      // The server has lost its data. What the user shared still holds.
      _log.info('Registering this device again');
      await _registering.run(() async {
        final sharing = _sharing[profile];
        if (sharing != null) await _api.register(sharing, profile: profile);
      });
      if (_sharing[profile] == null) return false;
      claimed = await _api.claim(profile: profile);
    }
    // Read now: the user can have changed it while the server was answering.
    final sharing = _sharing[profile] ?? const DeviceSharing(deviceName: '');
    for (final request in claimed) {
      answers.add(_runner.run(request, profile, sharing));
    }
    return claimed.isNotEmpty;
  }

  void _onFrame(HermesFrame frame) {
    switch (frame.event) {
      case ToolStartEvent(:final callId, :final name)
          when name.startsWith('mobile_') && !_serverSideTools.contains(name):
        if (_expected.containsKey(callId) || _sharing.isEmpty) return;
        unawaited(_expect(callId));
      case ToolCompleteEvent(:final callId):
        _expected[callId]?.cancel();
      default:
    }
  }

  /// Looks for the request of a running tool until the tool has its answer.
  /// Finding one is no reason to stop: it can belong to another tool.
  Future<void> _expect(String callId) async {
    final token = _expected[callId] = _life.child();
    try {
      for (final wait in _looks) {
        await token.delay(wait);
        await _claim();
        token.throwIfCancelled();
      }
    } on CancelledException {
      // The tool has its answer, or we are closing.
    } finally {
      _expected.remove(callId);
      token.dispose();
    }
  }

  void _claimInBackground() => unawaited(_claim());

  /// Stops listening and abandons what is running. The server gives the
  /// requests out again later.
  Future<void> close() async {
    _life.cancel('Closed');
    _runner.close();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
  }
}

/// What one look at the server has brought.
final class _Claimed {
  /// One for each request, complete when its answer is on its way back.
  final List<Future<void>> answers = [];
  (Exception, StackTrace)? failure;
}
