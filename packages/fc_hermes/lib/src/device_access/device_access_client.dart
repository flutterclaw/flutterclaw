import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/api_client.dart';
import '../connection/failure.dart';
import '../connection/hermes_connection.dart';
import '../connection/state.dart';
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
  final CancelToken _life = CancelToken();
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Future<List<Future<void>>>? _claiming;
  bool _claimAgain = false;

  /// What is shared, by profile.
  Map<String, DeviceSharing> get sharing => Map.unmodifiable(_sharing);

  /// Shares with the agent [profile], or changes what it gets. Requests for
  /// what is no longer shared are cancelled on both sides.
  ///
  /// The agent notices new tools after up to half a minute.
  Future<void> share(String profile, DeviceSharing sharing) async {
    // Less is in force at once, more only when the server knows it.
    final before = _sharing[profile];
    if (before != null) {
      _runner.restrict(
        profile,
        before.effectiveGrants.intersection(sharing.effectiveGrants),
      );
    }
    await _api.register(sharing, profile: profile);
    if (sharing.effectiveGrants.isEmpty) {
      _sharing.remove(profile);
    } else {
      _sharing[profile] = sharing;
    }
  }

  /// Takes everything back from the agent [profile].
  ///
  /// The phone stops answering even if the server cannot be told; the error
  /// says so, and the call should be repeated later.
  Future<void> withdraw(String profile) async {
    final before = _sharing.remove(profile);
    _runner.restrict(profile, const {});
    await _api.register(
      DeviceSharing(deviceName: before?.deviceName ?? 'Phone'),
      profile: profile,
    );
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
  /// Throws a [HermesFailure] or `HermesApiError` if the server cannot be
  /// asked.
  Future<int> claimNow() async {
    final answers = await _claim();
    await Future.wait(answers);
    return answers.length;
  }

  /// Fetches everything that waits. The result completes one by one.
  Future<List<Future<void>>> _claim() {
    if (_life.isCancelled || _sharing.isEmpty) return Future.value(const []);
    if (_claiming case final running?) {
      // What arrives now may be too late for the round in progress.
      _claimAgain = true;
      return running;
    }
    return _claiming = _claimAll().whenComplete(() => _claiming = null);
  }

  Future<List<Future<void>>> _claimAll() async {
    final answers = <Future<void>>[];
    do {
      _claimAgain = false;
      for (final profile in _sharing.keys.toList()) {
        for (var round = 0; round < _maxRounds; round++) {
          if (!await _claimFrom(profile, answers)) break;
        }
      }
    } while (_claimAgain && !_life.isCancelled);
    return answers;
  }

  /// Returns true if there may be more.
  Future<bool> _claimFrom(String profile, List<Future<void>> answers) async {
    final sharing = _sharing[profile];
    if (sharing == null || _life.isCancelled) return false;
    List<ClaimedRequest> claimed;
    try {
      claimed = await _api.claim(profile: profile);
    } on DeviceNotPaired {
      // The server has lost its data. What the user shared still holds.
      _log.info('Registering this device again');
      await _api.register(sharing, profile: profile);
      claimed = await _api.claim(profile: profile);
    }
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
        await _tryClaim();
        token.throwIfCancelled();
      }
    } on CancelledException {
      // The tool has its answer, or we are closing.
    } finally {
      _expected.remove(callId);
      token.dispose();
    }
  }

  void _claimInBackground() => unawaited(_tryClaim());

  Future<void> _tryClaim() async {
    try {
      await _claim();
    } on HermesFailure catch (failure) {
      _log.info('Could not ask for device requests: $failure');
    } on HermesApiError catch (error) {
      _log.warning('Device requests were refused: $error');
    } on DeviceNotPaired catch (error) {
      _log.warning('$error');
    }
  }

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
