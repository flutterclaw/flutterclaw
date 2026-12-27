import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../isolate/remote.dart';
import '../isolate/remote_work.dart';

final Logger _log = Logger('fc.host');

/// What the runtime reads without waiting, sent over whenever it changes.
@immutable
final class _HostState {
  const _HostState({
    required this.status,
    required this.tools,
    required this.hasShell,
    required this.isShellReady,
  });

  factory _HostState.of(HostServices host, {required bool withTools}) =>
      _HostState(
        status: host.status,
        tools: withTools ? host.tools.tools : null,
        hasShell: host.shell != null,
        isShellReady: host.shell?.isReady ?? false,
      );

  final DeviceStatus status;

  /// Null when they are the same as before: they are long, and the battery
  /// changes often.
  final List<HostTool>? tools;
  final bool hasShell;
  final bool isShellReady;
}

/// The services of the phone, for the isolate the agent lives in.
///
/// Flutter plugins work only in the main isolate, so every call crosses over to
/// the real [HostServices] there.
final class HostProxy implements HostServices {
  HostProxy._(this._host);

  /// Completes when the first state of the phone has arrived.
  static Future<HostProxy> connect(Remote<HostServices> host) async {
    final proxy = HostProxy._(host);
    final ready = Completer<void>();
    proxy._following = host
        .watch(_states)
        .listen(
          (state) {
            proxy._take(state);
            if (!ready.isCompleted) ready.complete();
          },
          onError: (Object error, StackTrace stack) {
            if (!ready.isCompleted) return ready.completeError(error, stack);
            _log.warning('The state of the phone is not up to date', error);
          },
        );
    await ready.future;
    return proxy;
  }

  final Remote<HostServices> _host;
  late final StreamSubscription<_HostState> _following;
  final StreamController<DeviceStatus> _statuses = StreamController.broadcast();
  late _HostState _state;

  @override
  late final SecretStore secrets = _Secrets(_host);

  @override
  late final WorkLeases leases = _Leases(_host);

  @override
  late final WakeScheduler wakes = _Wakes(_host);

  @override
  late final HostNotifier notifier = _Notifier(_host);

  late final _Tools _tools = _Tools(_host);
  late final _Shell _shell = _Shell(_host);

  @override
  HostToolProvider get tools => _tools;

  @override
  ShellExecutor? get shell => _state.hasShell ? _shell : null;

  @override
  DeviceStatus get status => _state.status;

  @override
  Stream<DeviceStatus> get statusChanges => _statuses.stream;

  Future<void> close() async {
    await _following.cancel();
    await _statuses.close();
    await _tools._changes.close();
  }

  void _take(_HostState state) {
    _state = state;
    if (state.tools case final tools?) _tools._take(tools);
    _shell.isReady = state.isShellReady;
    _statuses.add(state.status);
  }

  static Stream<_HostState> _states(HostServices host) {
    // Lasts until its listener cancels.
    // ignore: close_sinks
    late final StreamController<_HostState> controller;
    final sources = <StreamSubscription<void>>[];
    var isScheduled = false;
    var withTools = false;

    // Changes often come together, such as the charger and the battery level.
    void schedule({bool ofTools = false}) {
      withTools |= ofTools;
      if (isScheduled) return;
      isScheduled = true;
      scheduleMicrotask(() {
        isScheduled = false;
        if (controller.isClosed) return;
        controller.add(_HostState.of(host, withTools: withTools));
        withTools = false;
      });
    }

    controller = StreamController(
      onListen: () {
        sources
          ..add(host.statusChanges.listen((_) => schedule()))
          ..add(host.tools.changes.listen((_) => schedule(ofTools: true)));
        controller.add(_HostState.of(host, withTools: true));
      },
      onCancel: () => [for (final source in sources) source.cancel()].wait,
    );
    return controller.stream;
  }
}

final class _Secrets implements SecretStore {
  const _Secrets(this._host);

  final Remote<HostServices> _host;

  @override
  Future<String?> read(String name) => _host.run((h) => h.secrets.read(name));

  @override
  Future<void> write(String name, String value) =>
      _host.run((h) => h.secrets.write(name, value));

  @override
  Future<void> delete(String name) => _host.run((h) => h.secrets.delete(name));
}

final class _Tools implements HostToolProvider {
  _Tools(this._host);

  final Remote<HostServices> _host;
  // Closed by the proxy.
  // ignore: close_sinks
  final StreamController<void> _changes = StreamController.broadcast();

  @override
  List<HostTool> tools = const [];

  @override
  Stream<void> get changes => _changes.stream;

  void _take(List<HostTool> now) {
    tools = now;
    _changes.add(null);
  }

  @override
  Future<ToolResult> run(HostToolCall call) => outcomeOf(
    _host.watch(_onPhone(call, _run)),
    cancel: call.context.cancel,
    onProgress: (event) => call.context.onProgress?.call(event as ToolProgress),
  );

  static Future<Object> _run(HostToolProvider tools, HostToolCall call) =>
      tools.run(call);

  @override
  Future<ToolActionSummary> describe(HostToolCall call) => outcomeOf(
    _host.watch(_onPhone(call, _describe)),
    cancel: call.context.cancel,
  );

  static Future<Object> _describe(HostToolProvider tools, HostToolCall call) =>
      tools.describe(call);

  @override
  Future<void> turnEnded(String turnId) =>
      _host.run((h) => h.tools.turnEnded(turnId));

  /// Hands [call] to [use] on the other side. Its context cannot travel, because
  /// it holds functions of its isolate, so another one is made there.
  static Stream<Object> Function(HostServices host) _onPhone(
    HostToolCall call,
    Future<Object> Function(HostToolProvider tools, HostToolCall call) use,
  ) {
    final HostToolCall(:name, :arguments, :context) = call;
    return _rebuilt((
      name: name,
      arguments: arguments,
      agentId: context.agentId,
      principal: context.principal,
      workspace: context.workspace,
      sessionId: context.sessionId,
      callId: context.callId,
      turnId: context.turnId,
    ), use);
  }

  /// Apart from [_onPhone], so that the function that travels cannot hold the
  /// context.
  static Stream<Object> Function(HostServices host) _rebuilt(
    ({
      String name,
      JsonMap arguments,
      String agentId,
      Principal principal,
      String workspace,
      String? sessionId,
      String? callId,
      String? turnId,
    })
    call,
    Future<Object> Function(HostToolProvider tools, HostToolCall call) use,
  ) =>
      (host) => cancellable((cancel, emit) async {
        emit(
          await use(
            host.tools,
            HostToolCall(
              name: call.name,
              arguments: call.arguments,
              context: ToolContext(
                agentId: call.agentId,
                principal: call.principal,
                workspace: call.workspace,
                cancel: cancel,
                sessionId: call.sessionId,
                callId: call.callId,
                turnId: call.turnId,
                onProgress: emit,
              ),
            ),
          ),
        );
      });
}

/// The end of a command; its output went before.
@immutable
final class _ShellEnd {
  const _ShellEnd(this.exitCode, {required this.wasTruncated});

  final int exitCode;
  final bool wasTruncated;
}

final class _Shell implements ShellExecutor {
  _Shell(this._host);

  final Remote<HostServices> _host;

  @override
  bool isReady = false;

  @override
  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  }) async {
    final output = _Tail(command.maxOutputBytes);
    try {
      final end = await outcomeOf<_ShellEnd>(
        _host.watch(_execute(command)),
        cancel: cancel,
        onProgress: (event) {
          final chunk = event as Uint8List;
          output.add(chunk);
          onOutput?.call(chunk);
        },
      );
      return ShellResult(
        output: output.takeBytes(),
        exitCode: end.exitCode,
        wasTruncated: end.wasTruncated || output.wasCut,
      );
    } on CancelledException {
      return ShellResult(
        output: output.takeBytes(),
        exitCode: 130,
        wasTruncated: output.wasCut,
      );
    }
  }

  static Stream<Object> Function(HostServices host) _execute(
    ShellCommand command,
  ) =>
      (host) => cancellable((cancel, emit) async {
        final shell = host.shell;
        if (shell == null) throw StateError('There is no shell here');
        var isStreaming = false;
        final result = await shell.run(
          command,
          cancel: cancel,
          onOutput: (chunk) {
            isStreaming = true;
            emit(Uint8List.fromList(chunk));
          },
        );
        if (!isStreaming && result.output.isNotEmpty) {
          emit(Uint8List.fromList(result.output));
        }
        emit(_ShellEnd(result.exitCode, wasTruncated: result.wasTruncated));
      });
}

/// The last bytes of an output.
final class _Tail {
  _Tail(this._limit);

  final int _limit;
  final List<Uint8List> _chunks = [];
  int _length = 0;
  bool wasCut = false;

  void add(Uint8List chunk) {
    _chunks.add(chunk);
    _length += chunk.length;
    while (_length - _chunks.first.length >= _limit) {
      _length -= _chunks.removeAt(0).length;
      wasCut = true;
    }
  }

  Uint8List takeBytes() {
    final all = BytesBuilder(copy: false);
    _chunks.forEach(all.add);
    final bytes = all.takeBytes();
    if (bytes.length <= _limit) return bytes;
    wasCut = true;
    return Uint8List.sublistView(bytes, bytes.length - _limit);
  }
}

enum _LeaseState { granted, expired }

final class _Leases implements WorkLeases {
  const _Leases(this._host);

  final Remote<HostServices> _host;

  @override
  Future<WorkLease> acquire(WorkKind kind) {
    final lease = _Lease();
    final granted = Completer<WorkLease>();
    lease._holding = _host
        .watch(_hold(kind))
        .listen(
          (state) {
            switch (state) {
              case _LeaseState.granted:
                granted.complete(lease);
              case _LeaseState.expired:
                lease._expire();
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!granted.isCompleted) granted.completeError(error, stack);
            lease._expire();
          },
          onDone: () {
            if (!granted.isCompleted) granted.completeError(const RemoteGone());
            lease._expire();
          },
        );
    return granted.future;
  }

  static Stream<Object> Function(HostServices host) _hold(WorkKind kind) =>
      (host) => cancellable((cancel, emit) async {
        final lease = await host.leases.acquire(kind);
        try {
          emit(_LeaseState.granted);
          await Future.any([lease.expired, cancel.whenCancelled]);
          // The runtime saves its work first, then lets go.
          if (!cancel.isCancelled) emit(_LeaseState.expired);
          await cancel.whenCancelled;
        } finally {
          await lease.release();
        }
      });
}

final class _Lease implements WorkLease {
  late final StreamSubscription<Object> _holding;
  final Completer<void> _expired = Completer();

  void _expire() {
    if (!_expired.isCompleted) _expired.complete();
  }

  @override
  Future<void> get expired => _expired.future;

  @override
  Future<void> release() => _holding.cancel();
}

final class _Wakes implements WakeScheduler {
  _Wakes(this._host);

  final Remote<HostServices> _host;

  @override
  late final Stream<void> wakes = _host
      .watch<void>((h) => h.wakes.wakes)
      // At the end, there is nobody left to wake.
      .handleError((_) {}, test: (error) => error is RemoteGone)
      .asBroadcastStream();

  @override
  Future<void> schedule(DateTime? at, {required bool exact}) =>
      _host.run((h) => h.wakes.schedule(at, exact: exact));
}

final class _Notifier implements HostNotifier {
  const _Notifier(this._host);

  final Remote<HostServices> _host;

  @override
  void show(HostNotice notice) => _tell((h) => h.notifier.show(notice));

  @override
  void dismiss(String id) => _tell((h) => h.notifier.dismiss(id));

  void _tell(void Function(HostServices host) task) => _host
      .run(task)
      .onError<Object>((error, _) => _log.warning('No notification', error))
      .ignore();
}
