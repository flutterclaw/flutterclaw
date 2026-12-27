import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_gate.dart';
import '../../consent/lending_refused.dart';
import '../../consent/lending_request.dart';
import '../../consent/lending_rules.dart';
import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../shell/borrowed_shell.dart';
import '../shell/lendable_shell.dart';

/// The shell for the agents of one Hermes server.
///
/// The bridge has to ask about every action, also where the user allows a chat
/// or everything: the gate knows that, and this way each action is in the
/// history in the words of the server instead of its scripts.
final class HermesShell implements DeviceShell {
  HermesShell({
    required this._machineId,
    required this._phone,
    required this._book,
    required this._gate,
    required this._shell,
    required LendableShell source,
    required Clock clock,
  }) {
    bridge = DeviceBridge(
      shell: this,
      askConsent: _ask,
      facts: _factsOf(_phone.facts, source, isReady: _shell.isReady),
      settings: _settings(isUsable: false),
      clock: clock,
    );
    _source = source;
  }

  final String _machineId;
  final Phone _phone;
  final LendingBook _book;
  final LendingGate _gate;
  final BorrowedShell _shell;
  late final LendableShell _source;
  late final DeviceBridge bridge;

  /// Follows the rules. Returns whether any agent may use the shell.
  bool update(Set<String> agents) {
    final isUsable =
        _book.isLent(_machineId) &&
        _phone.abilities.contains(PhoneAbility.shell) &&
        _phone.permission(PhoneAbility.shell) != PermissionState.denied;
    final settings = _settings(isUsable: isUsable, agents: agents);
    bridge.update(
      settings: settings,
      facts: _factsOf(_phone.facts, _source, isReady: _shell.isReady),
    );
    return !settings.isOff;
  }

  /// What the server can see of the settings.
  String get outline => canonicalJson({
    'others': bridge.settings.otherAgents.name,
    'agents': {
      for (final MapEntry(:key, :value) in bridge.settings.agents.entries)
        key: value.name,
    },
    'ready': _shell.isReady,
  });

  DeviceBridgeSettings _settings({
    required bool isUsable,
    Set<String> agents = const {},
  }) {
    DeviceAccess of(String? agentId) =>
        isUsable && _accessOf(agentId) != Access.off
        ? DeviceAccess.ask
        : DeviceAccess.off;
    return DeviceBridgeSettings(
      deviceId: _phone.facts.id,
      connectionId: _machineId,
      otherAgents: of(null),
      agents: {
        for (final agent in agents)
          if (of(agent) != of(null)) agent: of(agent),
      },
    );
  }

  Access _accessOf(String? agentId) =>
      _book.rulesOf(Borrower(_machineId, agentId))[PhoneAbility.shell].change;

  /// Older servers do not say which agent asks. Then the strictest decision
  /// about any of them holds.
  Borrower _borrowerOf(String? profile) {
    if (profile != null) return Borrower(_machineId, profile);
    String? strictest;
    for (final agent in _book.agentsOf(_machineId)) {
      if (_accessOf(agent).index < _accessOf(strictest).index) {
        strictest = agent;
      }
    }
    return Borrower(_machineId, strictest);
  }

  Future<DeviceConsent> _ask(
    DeviceConsentRequest request,
    CancelToken cancel,
  ) async {
    try {
      await _gate.pass(
        LendingRequest(
          borrower: _borrowerOf(request.profile),
          action: switch (request.tool) {
            'read_file' => LentAction.readFile,
            'write_file' || 'patch' => LentAction.writeFile,
            'search_files' => LentAction.searchFiles,
            'process_manage' => LentAction.manageProcess,
            _ => LentAction.runCommand,
          },
          detail: _detailOf(request),
          chatId: request.sessionId,
        ),
        (_, _) async {},
        cancel: cancel,
      );
      return DeviceConsent.once;
    } on LendingRefused {
      return DeviceConsent.refused;
    } on PhoneUnavailable {
      return DeviceConsent.refused;
    }
  }

  /// The summary of a command is its first line, which the detail has as well.
  /// Everything else is shown in full: what the file is, and what is in it.
  static String _detailOf(DeviceConsentRequest request) {
    final detail = request.detail ?? '';
    final summary = request.summary;
    if (detail.trim().isEmpty) return summary;
    const plain = 'Run a command: ';
    final isRepeated =
        summary.startsWith(plain) &&
        detail.startsWith(summary.substring(plain.length));
    return isRepeated ? detail : '$summary\n$detail';
  }

  @override
  Future<ShellProcess> start(ShellScript script) async =>
      _Process(_shell, _borrowerOf(script.profile), script);

  @override
  Future<void> stopBackground({String? profile}) => _shell.stop(
    (borrower) =>
        borrower.machineId == _machineId &&
        (profile == null || borrower.agentId == profile),
  );

  Future<void> close() => bridge.close();

  static DeviceFacts _factsOf(
    PhoneFacts phone,
    LendableShell source, {
    required bool isReady,
  }) => DeviceFacts(
    osVersion:
        '${source.systemName} in a sandbox on ${phone.system} '
        '${phone.systemVersion}',
    arch: phone.architecture,
    hostname: phone.name,
    shell:
        'bash in a Linux sandbox on a phone (${phone.model}). '
        '${BorrowedShell.home} is yours and stays; files, photos and apps of '
        'the phone are not visible here. Programs can be installed with apk.',
    isShellAvailable: isReady,
    home: BorrowedShell.home,
    workingDirectory: BorrowedShell.home,
    temporaryDirectory: BorrowedShell.temporary,
    appVersion: phone.appVersion,
  );
}

final class _Process implements ShellProcess {
  _Process(BorrowedShell shell, Borrower borrower, ShellScript script) {
    unawaited(_run(shell, borrower, script));
  }

  final StreamController<List<int>> _output = StreamController();
  final Completer<int> _exitCode = Completer();
  final CancelToken _cancel = CancelToken();
  int _sent = 0;

  @override
  Stream<List<int>> get output => _output.stream;

  @override
  Future<int> get exitCode => _exitCode.future;

  @override
  void kill() => _cancel.cancel('Killed');

  Future<void> _run(
    BorrowedShell shell,
    Borrower borrower,
    ShellScript script,
  ) async {
    int code;
    try {
      final ShellScript(:command, :stdin, :isLogin) = script;
      final result = await shell.run(
        borrower,
        script: command,
        cancel: _cancel,
        // The bridge has a limit for each command. This one only makes sure
        // that there is an end.
        timeout: const Duration(hours: 25),
        stdin: stdin == null ? null : utf8.encode(stdin),
        isLogin: isLogin,
        onOutput: _send,
      );
      // What an executor has not sent along the way.
      if (!result.wasTruncated && result.output.length > _sent) {
        _send(result.output.sublist(_sent));
      }
      code = result.exitCode;
    } on CancelledException {
      code = 130;
    } on Object catch (error) {
      // Part of it may have run, so this is a result and not an error.
      code = _sent > 0 ? 1 : 127;
      _send(
        utf8.encode(
          error is PhoneUnavailable ? error.message : 'The sandbox failed.',
        ),
      );
    }
    _exitCode.complete(code);
    // Without a listener this never completes.
    unawaited(_output.close());
    _cancel.dispose();
  }

  void _send(List<int> chunk) {
    _sent += chunk.length;
    _output.add(chunk);
  }
}
