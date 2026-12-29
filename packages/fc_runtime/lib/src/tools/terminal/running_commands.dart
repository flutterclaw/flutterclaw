import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../../api/terminal.dart';
import '../../kernel/kernel.dart';
import '../text_window.dart';

/// The commands that run in the foreground now. Nothing of it is stored.
final class RunningCommands implements ForegroundCommands {
  RunningCommands(this._kernel);

  final Kernel _kernel;
  final Map<String, ForegroundRun> _running = {};
  final StreamController<void> _changes = StreamController.broadcast();
  int _count = 0;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  List<RunningCommand> inSession(String sessionId) {
    final session = _kernel.sessions.resolve(sessionId);
    return [
      for (final run in _running.values)
        if (_kernel.sessions.resolve(run.sessionId) == session) run.shown,
    ];
  }

  @override
  void stop(String id) =>
      _running[id]?._stop.cancel('The user stopped the command.');

  @override
  bool type(String id, String text) => _running[id]?._type(text) ?? false;

  @override
  void endInput(String id) => _running[id]?._endInput();

  /// The command has begun. [stop] ends it; with [takesInput], what is typed is
  /// in [ForegroundRun.typed].
  ForegroundRun begin({
    required String sessionId,
    required String command,
    required CancelToken stop,
    required bool takesInput,
    bool isOfUser = false,
  }) {
    final run = ForegroundRun._(
      this,
      id: 'run-${++_count}',
      sessionId: sessionId,
      command: command,
      stop: stop,
      input: takesInput ? StreamController() : null,
      isOfUser: isOfUser,
    );
    _running[run.id] = run;
    _changed();
    return run;
  }

  void _changed() {
    _isBehind = false;
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Some programs print a line a thousand times a second.
  static const Duration _pace = Duration(milliseconds: 150);
  Timer? _resting;
  bool _isBehind = false;

  void _wrote() {
    if (!_changes.hasListener) return;
    if (_resting != null) {
      _isBehind = true;
      return;
    }
    _changed();
    _resting = Timer(_pace, () {
      _resting = null;
      if (_isBehind) _wrote();
    });
  }
}

/// One of the [RunningCommands], for the tool that waits for it.
final class ForegroundRun {
  ForegroundRun._(
    this._commands, {
    required this.id,
    required this.sessionId,
    required this.command,
    required this._stop,
    required this._input,
    required this.isOfUser,
  });

  /// Enough to see what is asked.
  static const int _kept = 2000;

  final RunningCommands _commands;
  final String id;
  final String sessionId;
  final String command;
  final bool isOfUser;
  final CancelToken _stop;
  final StreamController<List<int>>? _input;
  String _output = '';
  bool _hasTyped = false;

  /// The input of the command. Null when it has none.
  Stream<List<int>>? get typed => _input?.stream;

  bool get hasTyped => _hasTyped;

  bool get _takesInput => !(_input?.isClosed ?? true);

  RunningCommand get shown => RunningCommand(
    id: id,
    command: command,
    takesInput: _takesInput,
    output: _output,
    isOfUser: isOfUser,
  );

  /// The command has printed [text].
  void wrote(String text) {
    _output = safeTail(_output + text, _kept);
    _commands._wrote();
  }

  bool _type(String text) {
    if (!_takesInput) return false;
    _hasTyped = true;
    _input!.add(utf8.encode(text));
    return true;
  }

  void _endInput() {
    if (!_takesInput) return;
    unawaited(_input!.close());
    _commands._changed();
  }

  /// The command is over.
  void end() {
    unawaited(_input?.close());
    _commands._running.remove(id);
    _commands._changed();
  }
}
