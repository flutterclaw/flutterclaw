import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart'
    show PhoneModel, PhoneModelEvent, PhoneModelRequest, PhoneModelState;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../isolate/remote.dart';
import '../isolate/remote_work.dart';
import 'remote_leases.dart';
import 'remote_shell.dart';

final Logger _log = Logger('fc.host');

/// What the runtime reads without waiting, sent over whenever it changes.
@immutable
final class _HostState {
  const _HostState({
    required this.status,
    required this.phrases,
    required this.tools,
    required this.hasShell,
    required this.isShellReady,
    required this.shellSetup,
    required this.screenReach,
    required this.canSpeak,
    required this.phoneModel,
    required this.downloadable,
  });

  factory _HostState.of(
    HostServices host, {
    required bool withTools,
    required bool withPhrases,
  }) => _HostState(
    status: host.status,
    phrases: withPhrases ? host.phrases : null,
    tools: withTools ? host.tools.tools : null,
    hasShell: host.shell != null,
    isShellReady: host.shell?.isReady ?? false,
    shellSetup: switch (host.shell) {
      final SetUpShell shell => shell.setup,
      _ => null,
    },
    screenReach: host.tools.screenReach,
    canSpeak: host.speechSynthesis != null,
    phoneModel: host.phoneModel.state,
    downloadable: host.phoneModel.downloadable,
  );

  final DeviceStatus status;

  /// These two are null when they are the same as before: they are long, and the
  /// battery changes often.
  final Phrases? phrases;
  final List<HostTool>? tools;
  final bool hasShell;
  final bool isShellReady;
  final ShellSetup? shellSetup;
  final ScreenReach screenReach;
  final bool canSpeak;
  final PhoneModelState? phoneModel;
  final List<PhoneModelState> downloadable;
}

/// What is said in a recording. Null when the phone cannot do it.
@immutable
final class _Heard {
  const _Heard(this.text);

  final String? text;
}

/// A picture as a model gets it. Null when the phone cannot make one.
@immutable
final class _Copied {
  const _Copied(this.jpeg);

  final Uint8List? jpeg;
}

/// The sound of something said. Null when the phone could not say it.
@immutable
final class _Said {
  const _Said(this.sound);

  final List<int>? sound;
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
    await proxy.tools.beginAnew();
    return proxy;
  }

  final Remote<HostServices> _host;
  late final StreamSubscription<_HostState> _following;
  final StreamController<DeviceStatus> _statuses = StreamController.broadcast();
  late _HostState _state;

  @override
  late final SecretStore secrets = _Secrets(_host);

  @override
  late final WorkLeases leases = RemoteLeases(_host);

  @override
  late final WakeScheduler wakes = _Wakes(_host);

  @override
  late final PlaceWatcher places = _Places(_host);

  @override
  late final HostNotifier notifier = _Notifier(_host);

  late final _Tools _tools = _Tools(_host);
  late final RemoteShell _shell = RemoteShell(_host);

  @override
  HostToolProvider get tools => _tools;

  @override
  ShellExecutor? get shell => _state.hasShell ? _shell : null;

  @override
  SpeechSynthesis? get speechSynthesis => _state.canSpeak ? _speech : null;

  late final SpeechSynthesis _speech = _Speech(_host);

  @override
  PhoneModel get phoneModel => _phoneModel;

  late final _PhoneModel _phoneModel = _PhoneModel(_host);

  @override
  DeviceStatus get status => _state.status;

  @override
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  }) async {
    final heard = await outcomeOf<_Heard>(
      _host.watch(_transcribe(path, mimeType, language)),
      cancel: cancel,
    );
    return heard.text;
  }

  static Stream<Object> Function(HostServices host) _transcribe(
    String path,
    String mimeType,
    String? language,
  ) =>
      (host) => cancellable(
        (cancel, emit) async => emit(
          _Heard(
            await host.transcribe(
              path,
              mimeType: mimeType,
              language: language,
              cancel: cancel,
            ),
          ),
        ),
      );

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  }) async {
    final copied = await outcomeOf<_Copied>(
      _host.watch(_copyPicture(path, maxSide)),
      cancel: cancel,
    );
    return copied.jpeg;
  }

  static Stream<Object> Function(HostServices host) _copyPicture(
    String path,
    int maxSide,
  ) =>
      (host) => cancellable(
        (cancel, emit) async => emit(
          _Copied(
            await host.copyPicture(path, maxSide: maxSide, cancel: cancel),
          ),
        ),
      );

  @override
  Phrases get phrases => _phrases;
  Phrases _phrases = const Phrases();

  @override
  Stream<DeviceStatus> get statusChanges => _statuses.stream;

  Future<void> close() async {
    await _following.cancel();
    await _statuses.close();
    await _tools._changes.close();
    await _tools._reaches.close();
  }

  void _take(_HostState state) {
    _state = state;
    _phrases = state.phrases ?? _phrases;
    if (state.tools case final tools?) _tools._take(tools);
    _tools._reachesTo(state.screenReach);
    _phoneModel
      ..state = state.phoneModel
      ..downloadable = state.downloadable;
    _shell
      ..isReady = state.isShellReady
      ..setup = state.shellSetup;
    _statuses.add(state.status);
  }

  static Stream<_HostState> _states(HostServices host) {
    // Lasts until its listener cancels.
    // ignore: close_sinks
    late final StreamController<_HostState> controller;
    final sources = <StreamSubscription<void>>[];
    var isScheduled = false;
    var withTools = false;
    Phrases? sent;

    void send() {
      final phrases = host.phrases;
      controller.add(
        _HostState.of(
          host,
          withTools: withTools,
          withPhrases: !identical(phrases, sent),
        ),
      );
      sent = phrases;
      withTools = false;
    }

    // Changes often come together, such as the charger and the battery level.
    void schedule({bool ofTools = false}) {
      withTools |= ofTools;
      if (isScheduled) return;
      isScheduled = true;
      scheduleMicrotask(() {
        isScheduled = false;
        if (controller.isClosed) return;
        send();
      });
    }

    controller = StreamController(
      onListen: () {
        sources
          ..add(host.statusChanges.listen((_) => schedule()))
          ..add(host.tools.changes.listen((_) => schedule(ofTools: true)))
          // At once: what the agent does next must not arrive before it.
          ..add(host.tools.screenReaches.listen((_) => send()));
        withTools = true;
        send();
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

  @override
  Future<void> beginAnew() => _host.run((h) => h.tools.beginAnew());

  @override
  ScreenReach screenReach = ScreenReach.nobody;
  // Closed by the proxy.
  // ignore: close_sinks
  final StreamController<ScreenReach> _reaches = StreamController.broadcast();

  @override
  Stream<ScreenReach> get screenReaches => _reaches.stream;

  void _reachesTo(ScreenReach now) {
    if (now == screenReach) return;
    screenReach = now;
    _reaches.add(now);
  }

  @override
  Future<void> userAsked({required bool isWaiting}) =>
      _host.run((h) => h.tools.userAsked(isWaiting: isWaiting));

  /// Hands [call] to [use] on the other side. Its context cannot travel, because
  /// it holds functions of its isolate, so another one is made there.
  static Stream<Object> Function(HostServices host) _onPhone(
    HostToolCall call,
    Future<Object> Function(HostToolProvider tools, HostToolCall call) use,
  ) {
    final HostToolCall(:name, :arguments, :context, :messenger) = call;
    return _rebuilt((
      name: name,
      arguments: arguments,
      agentId: context.agentId,
      principal: context.principal,
      workspace: context.workspace,
      sessionId: context.sessionId,
      callId: context.callId,
      turnId: context.turnId,
      messenger: messenger,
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
      String? messenger,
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
              messenger: call.messenger,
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
  Future<void> schedule(DateTime? at) => _host.run((h) => h.wakes.schedule(at));
}

final class _Places implements PlaceWatcher {
  _Places(this._host);

  final Remote<HostServices> _host;

  @override
  late final Stream<PlaceCrossing> crossings = _host
      .watch<PlaceCrossing>((h) => h.places.crossings)
      .handleError((_) {}, test: (error) => error is RemoteGone)
      .asBroadcastStream();

  @override
  Future<void> watch(List<WatchedPlace> places) =>
      _host.run((h) => h.places.watch(places));

  @override
  Future<void> confirm(String id) => _host.run((h) => h.places.confirm(id));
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

final class _Speech implements SpeechSynthesis {
  const _Speech(this._host);

  final Remote<HostServices> _host;

  @override
  Future<List<int>?> synthesize(
    String text, {
    String? language,
    bool prefersOpus = false,
    CancelToken? cancel,
  }) async {
    final said = await outcomeOf<_Said>(
      _host.watch(_synthesize(text, language, prefersOpus: prefersOpus)),
      cancel: cancel,
    );
    return said.sound;
  }

  static Stream<Object> Function(HostServices host) _synthesize(
    String text,
    String? language, {
    required bool prefersOpus,
  }) =>
      (host) => cancellable(
        (cancel, emit) async => emit(
          _Said(
            await host.speechSynthesis?.synthesize(
              text,
              language: language,
              prefersOpus: prefersOpus,
              cancel: cancel,
            ),
          ),
        ),
      );
}

/// The models run where the plugins are, and its words come over one by one.
final class _PhoneModel implements PhoneModel {
  _PhoneModel(this._host);

  final Remote<HostServices> _host;

  @override
  PhoneModelState? state;

  @override
  List<PhoneModelState> downloadable = const [];

  @override
  Stream<PhoneModelEvent> answer(PhoneModelRequest request) =>
      _host.watch(_answer(request));

  /// Apart, so that the function that travels holds the request alone.
  static Stream<PhoneModelEvent> Function(HostServices host) _answer(
    PhoneModelRequest request,
  ) =>
      (host) => host.phoneModel.answer(request);
}
