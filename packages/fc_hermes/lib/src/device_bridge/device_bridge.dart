import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../connection/device_port.dart';
import '../wire/server_info.dart';
import 'command_runner.dart';
import 'device_consent.dart';
import 'device_settings.dart';
import 'device_shell.dart';
import 'grant_book.dart';

/// A command in progress.
final class RunningDeviceCommand {
  const RunningDeviceCommand._({
    required this.sessionId,
    required this.profile,
    required this.command,
    required this.startedAt,
    required this._requestId,
    required this._token,
  });

  final String sessionId;
  final String? profile;
  final String command;
  final DateTime startedAt;
  final String _requestId;
  final CancelToken _token;
}

/// Lends the shell of this phone to the agents of one server, within what the
/// user has allowed.
///
/// Never use it for the gateway on this phone, which has the shell anyway.
final class DeviceBridge implements DevicePort {
  DeviceBridge({
    required DeviceShell shell,
    required this._askConsent,
    required this._facts,
    required this._settings,
    this.maxRunning = 8,
    this._clock = const SystemClock(),
    Logger? logger,
  }) : _shell = shell,
       _runner = CommandRunner(shell),
       _grants = GrantBook(_clock),
       _log = logger ?? Logger('fc.hermes.device_bridge');

  static const int _refusedCode = 4403;
  static const int _wrongDeviceCode = 4404;
  static const int _cannotRunCode = 4500;

  /// Commands at the same time. Android kills apps with too many processes.
  final int maxRunning;

  final DeviceShell _shell;
  final CommandRunner _runner;
  final AskDeviceConsent _askConsent;
  final Clock _clock;
  final GrantBook _grants;
  final Logger _log;
  final Map<String, CancelToken> _questions = {};
  final Map<String, RunningDeviceCommand> _running = {};
  final StreamController<void> _changes = StreamController.broadcast();

  DeviceFacts _facts;
  DeviceBridgeSettings _settings;
  HermesServerFeatures _features = const HermesServerFeatures();
  DeclareDevice? _declare;
  String? _declared;
  bool _isDeclaring = false;

  DeviceBridgeSettings get settings => _settings;

  /// The server knows this phone and may use it.
  bool get isOffered => _declared != null && !_settings.isOff;

  /// The user wants to share, but this server is too old to respect the limits
  /// the user has set, so nothing is offered.
  bool get isServerTooOld =>
      _declare != null &&
      !_settings.isOff &&
      describeDevice(_facts, _settings, _features) == null;

  /// Fires when [liveGrants] or [running] change, for an indicator that is
  /// visible while an agent has access.
  Stream<void> get changes => _changes.stream;

  List<DeviceShellGrant> get liveGrants => _grants.live.toList();

  List<RunningDeviceCommand> get running => _running.values.toList();

  /// Takes effect at once: agents that may do less lose their grants, and what
  /// runs for an agent that is off is killed.
  void update({DeviceBridgeSettings? settings, DeviceFacts? facts}) {
    final before = _settings;
    _settings = settings ?? before;
    _facts = facts ?? _facts;
    if (settings != null) {
      _grants.revokeWhere(
        (grant) =>
            _settings.accessOf(grant.profile) != before.accessOf(grant.profile),
      );
      for (final command in _running.values.toList()) {
        if (_settings.accessOf(command.profile) == DeviceAccess.off) {
          command._token.cancel('Switched off');
        }
      }
      for (final profile in _settings.switchedOffSince(before)) {
        unawaited(_stopBackground(profile));
      }
      _notify();
    }
    unawaited(_announce());
  }

  /// Ends every grant and every command, like an emergency stop. Agents have
  /// to ask again.
  Future<void> stopEverything() async {
    _grants.revokeWhere((_) => true);
    for (final command in _running.values.toList()) {
      command._token.cancel('Stopped by the user');
    }
    _notify();
    await _stopBackground(null);
  }

  @override
  void connected(HermesServerFeatures features, DeclareDevice declare) {
    _features = features;
    _declare = declare;
    _declared = null;
    unawaited(_announce());
  }

  @override
  void disconnected() {
    _declare = null;
    _declared = null;
    for (final question in _questions.values.toList()) {
      question.cancel('Disconnected');
    }
    // Their results have nobody to go to any more.
    for (final command in _running.values.toList()) {
      command._token.cancel('Disconnected');
    }
    // The server can no longer give back what was for one action. Grants for a
    // chat stay for the next connection.
    _grants.revokeWhere((grant) => grant.isOnce);
    _notify();
  }

  @override
  void withdrawn(String requestId) {
    _questions[requestId]?.cancel('Withdrawn');
    _grants.revokeRequest(requestId);
    for (final command in _running.values.toList()) {
      if (command._requestId == requestId) command._token.cancel('Withdrawn');
    }
    _notify();
  }

  /// Tells the server the latest state, one call after the other.
  Future<void> _announce() async {
    if (_isDeclaring) return;
    _isDeclaring = true;
    try {
      while (true) {
        final declare = _declare;
        if (declare == null) return;
        final device =
            describeDevice(_facts, _settings, _features) ??
            // Offered before and no longer describable: take it back.
            (_declared == null || !_features.deviceBridge
                ? null
                : {'device_id': _settings.deviceId, 'mode': 'off'});
        if (device == null) return;
        // An agent cannot use what was never offered, so there is nothing to
        // switch off either.
        if (_declared == null && device['mode'] == 'off') return;
        final text = canonicalJson(device);
        if (text == _declared) return;
        // Requests can come before the answer.
        _declared = text;
        try {
          await declare(device);
        } on RpcError catch (error) {
          if (identical(declare, _declare)) _declared = null;
          _log.warning('The server did not accept this device: $error');
          return;
        } on Exception catch (error) {
          // The connection is gone. The next one starts anew.
          _log.fine('This device was not announced: ${error.runtimeType}');
          if (identical(declare, _declare)) return;
        }
      }
    } finally {
      _isDeclaring = false;
    }
  }

  @override
  Future<JsonMap> handle(String requestId, String method, JsonMap params) {
    if (_declared == null) {
      throw const RpcError(
        _wrongDeviceCode,
        'This device is not offered on this connection.',
      );
    }
    if (params.str('device_id') != _settings.deviceId) {
      throw const RpcError(_wrongDeviceCode, 'This is a different device.');
    }
    return switch (method) {
      'device.authorize' => _authorize(requestId, params),
      'device.exec' => _execute(requestId, params),
      'device.cancel' => Future.value({'cancelled': _cancel(params)}),
      'device.release' => Future.value({'released': _release(params)}),
      _ => throw RpcError(
        RpcError.methodNotFoundCode,
        'unknown method: $method',
      ),
    };
  }

  Future<JsonMap> _authorize(String requestId, JsonMap params) async {
    final sessionId = params.requireStr('session_id');
    final profile = params.text('profile');
    final access = _settings.accessOf(profile);
    if (access == DeviceAccess.off) {
      return const {'denied': true, 'reason': 'off'};
    }
    var consent = DeviceConsent.forThisChat;
    if (access == DeviceAccess.ask) {
      final token = _questions[requestId] = CancelToken();
      try {
        consent = await token.race(
          _askConsent(
            DeviceConsentRequest(
              sessionId: sessionId,
              profile: profile,
              tool: params.str('tool') ?? '',
              summary: params.str('summary') ?? '',
              detail: params.str('detail'),
            ),
            token,
          ),
        );
      } on CancelledException {
        if (token.isCancelled) rethrow;
        // The question was put away without an answer.
        consent = DeviceConsent.refused;
      } finally {
        _questions.remove(requestId);
      }
      // The user may have switched the agent off while the question was open.
      if (_settings.accessOf(profile) == DeviceAccess.off) {
        return const {'denied': true, 'reason': 'off'};
      }
    }
    if (consent == DeviceConsent.refused) {
      return const {'denied': true};
    }
    final isOnce = consent == DeviceConsent.once;
    final grant = _grants.issue(
      sessionId: sessionId,
      profile: profile,
      isOnce: isOnce,
      requestId: requestId,
    );
    _notify();
    return {
      'grant': grant.token,
      'scope': isOnce ? 'once' : 'session',
      'expires_in_s': GrantBook.lifetime.inSeconds,
    };
  }

  Future<JsonMap> _execute(String requestId, JsonMap params) async {
    final sessionId = params.requireStr('session_id');
    final profile = params.text('profile');
    final id = params.requireStr('exec_id');
    final command = params.requireStr('command');
    if (_settings.accessOf(profile) == DeviceAccess.off) {
      throw const RpcError(
        _refusedCode,
        'The user has switched this device off.',
      );
    }
    _grants.check(
      params.str('grant') ?? '',
      sessionId: sessionId,
      profile: profile,
    );
    if (_running.containsKey(id)) {
      throw const RpcError(_refusedCode, 'This exec_id is already running.');
    }
    if (!_facts.isShellAvailable) {
      throw const RpcError(
        _cannotRunCode,
        'There is no shell on this device yet.',
      );
    }
    if (_running.length >= maxRunning) {
      throw const RpcError(
        _cannotRunCode,
        'Too many commands are running on this device.',
      );
    }
    final token = CancelToken();
    _running[id] = RunningDeviceCommand._(
      sessionId: sessionId,
      profile: profile,
      command: command,
      startedAt: _clock.now(),
      requestId: requestId,
      token: token,
    );
    _notify();
    try {
      return await _runner.run(
        ShellScript(
          command: command,
          isLogin: params.flag('login'),
          stdin: params.str('stdin'),
          profile: profile,
        ),
        timeout: Duration(
          seconds: (params.integer('timeout_s') ?? 180).clamp(1, 86400),
        ),
        cancel: token,
        directory: params.text('cwd'),
      );
    } finally {
      _running.remove(id);
      _notify();
    }
  }

  bool _cancel(JsonMap params) {
    final command = _running[params.str('exec_id')];
    if (command == null ||
        command.sessionId != params.str('session_id') ||
        command.profile != params.text('profile')) {
      return false;
    }
    command._token.cancel('Cancelled by the agent');
    return true;
  }

  bool _release(JsonMap params) {
    final released = _grants.release(
      params.str('grant') ?? '',
      sessionId: params.str('session_id') ?? '',
      profile: params.text('profile'),
    );
    if (released) _notify();
    return released;
  }

  Future<void> _stopBackground(String? profile) async {
    try {
      await _shell.stopBackground(profile: profile);
    } on Exception catch (error, stack) {
      _log.severe(
        'Background commands may still run: ${error.runtimeType}',
        null,
        stack,
      );
    }
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Kills what runs. The connection must be closed first.
  Future<void> close() async {
    disconnected();
    _grants.revokeWhere((_) => true);
    await _changes.close();
  }
}
