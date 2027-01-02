import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import '../shared/send_trouble.dart';
import 'channel_environment.dart';
import 'chat_origin.dart';
import 'managed_channel.dart';
import 'outlets.dart';
import 'owner_link.dart';
import 'presenter.dart';
import 'questions.dart';
import 'spoken_answers.dart';
import 'turn_watch.dart';
import 'work_guard.dart';

final Logger _log = Logger('fc.channels');

/// The messaging channels of this phone.
///
/// Create it, pass it to `ClawRuntime.attachChannels`, and call [start]. [close]
/// it before the runtime; the [ServiceClient] belongs to the caller. With every
/// channel connected and nothing happening there is no timer.
final class LocalChannelHub implements ChannelHub {
  /// Messages of one person that follow each other within [partsWindow] become
  /// one prompt. [patience] is how long a connection, a message on its way out
  /// or a command gets to end when a channel is stopped. [visit] is how long
  /// fetching may take when the system wakes the suspended app; iOS gives it
  /// half a minute for everything.
  LocalChannelHub(
    this._runtime, {
    required List<ChannelKind> kinds,
    required ServiceClient http,
    this._clock = const SystemClock(),
    Random? random,
    Duration partsWindow = const Duration(milliseconds: 600),
    Duration patience = const Duration(seconds: 5),
    this._visit = const Duration(seconds: 15),
  }) {
    final env = ChannelEnvironment(
      runtime: _runtime,
      http: http,
      clock: _clock,
      random: random ?? Random(),
      origins: _origins,
      watch: _watch,
      outlets: _outlets,
      questions: _questions,
      guard: _guard,
      partsWindow: partsWindow,
      patience: patience,
      onChanged: _announce,
      onConnected: _onConnected,
    );
    _presenter = Presenter(
      _runtime,
      origins: _origins,
      outlets: _outlets,
      showsProgress: (channel) =>
          _channels[channel]?.config.rules.showsProgress ?? false,
      clock: _clock,
    );
    _spoken = SpokenAnswers(
      _runtime,
      origins: _origins,
      isWanted: (channel) =>
          _channels[channel]?.config.rules.answersAloud ?? false,
      needsOpus: (channel) => _outlets.traitsOf(channel).needsOpus,
      guard: _guard,
    );
    for (final kind in kinds) {
      _channels[kind.id] = ManagedChannel(kind, env);
    }
  }

  final ClawRuntime _runtime;
  final Duration _visit;
  final Clock _clock;
  late final WorkGuard _guard = WorkGuard(_runtime.host.leases);
  final Map<String, ManagedChannel> _channels = {};
  final StreamController<void> _changes = StreamController.broadcast();
  late final Presenter _presenter;
  late final SpokenAnswers _spoken;
  late final ChatOrigins _origins = ChatOrigins(
    _runtime,
    isChannel: _channels.containsKey,
    aliasesOf: (channel, sender) =>
        _channels[channel]?.aliasesOf(sender) ?? const {},
  );
  late final Outlets _outlets = Outlets(
    (channel) => _channels[channel]?.supervisor,
  );
  late final Questions _questions = Questions(
    _runtime,
    origins: _origins,
    outlets: _outlets,
    clock: _clock,
    principalOf: (origin) => principalOf(
      origin.channel,
      origin.sender,
      origin.kind,
      _channels[origin.channel]!.config.rules,
    ),
  );
  late final TurnWatch _watch = TurnWatch(
    _runtime,
    isChat: _origins.isChat,
    onEvent: _onTurnEvent,
  );
  StreamSubscription<DeviceStatus>? _status;
  StreamSubscription<RuntimeEvent>? _catalog;
  StreamSubscription<void>? _wakes;
  CancelToken? _syncing;
  bool _isSuspended = false;
  bool _isStarted = false;
  bool _isClosed = false;

  /// Connects every channel that is turned on. Completes before they are
  /// connected.
  Future<void> start() async {
    if (_isStarted || _isClosed) return;
    _isStarted = true;
    _status = _runtime.host.statusChanges.listen(_onStatus);
    _wakes = _runtime.host.wakes.wakes.listen((_) => unawaited(_look()));
    _catalog = _runtime.events
        .where((event) => event is CatalogChanged)
        .cast<CatalogChanged>()
        .listen(_onCatalog);
    _watch.start();
    _presenter.joinRunning();
    _questions.joinRunning();
    await Future.wait([
      for (final channel in _channels.values) channel.start(),
    ]);
  }

  void _onStatus(DeviceStatus status) {
    for (final channel in _channels.values) {
      channel.supervisor.onStatus(status);
      _inBackground(channel.kind.id, channel.retryLocked);
    }
  }

  /// The settings may have been changed in a file, by a client or by a command.
  void _onCatalog(CatalogChanged event) {
    if (event.catalog != Catalog.config && event.catalog != Catalog.agents) {
      return;
    }
    for (final channel in _channels.values) {
      _inBackground(channel.kind.id, channel.follow);
    }
  }

  void _inBackground(String channel, Future<void> Function() work) => work()
      .then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) =>
            _log.severe('$channel: ${error.runtimeType}', null, stack),
      )
      .ignore();

  void _onTurnEvent(RuntimeEvent event) {
    _presenter.on(event);
    _questions.on(event);
    _spoken.on(event);
    if (event case TurnCompleted(:final admissionId)) {
      final admission = _runtime.prompts.find(admissionId);
      if (admission != null) _origins.forget(admission);
    }
  }

  void _onConnected(String channel) {
    _questions.retry(channel);
    _inBackground(channel, () => _presenter.cleanUp(channel));
  }

  void _announce() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Closes every connection until [resume], because the system is about to stop
  /// the app from running. Messages wait meanwhile.
  Future<void> suspend() {
    _isSuspended = true;
    _syncing?.cancel('suspended');
    return Future.wait([
      for (final channel in _channels.values) channel.supervisor.suspend(),
    ]);
  }

  Future<void> resume() {
    _isSuspended = false;
    _syncing?.cancel('resumed');
    return Future.wait([
      for (final channel in _channels.values) channel.supervisor.resume(),
    ]);
  }

  /// The phone has another way to the internet, such as the mobile network in
  /// place of the Wi-Fi. Connections over the old one die without a word.
  Future<void> networkChanged() async {
    if (!_isSuspended) await _look();
  }

  /// The system woke the phone. Connections that are kept may have died while it
  /// slept. The suspended app has none and fetches what waits on the services;
  /// what a routine has to say can go out afterwards.
  Future<void> _look() async {
    if (_isClosed || _syncing != null) return;
    if (!_runtime.host.status.isOnline) return;
    final isSuspended = _isSuspended;
    final cancel = _syncing = CancelToken();
    final timer = Timer(_visit, () => cancel.cancel('out of time'));
    try {
      await _guard.during(
        () => cancel.race(
          Future.wait([
            for (final channel in _channels.values)
              if (!isSuspended)
                channel.supervisor.check()
              else if (channel.kind.traits.canSync)
                channel.supervisor.sync(cancel),
          ]),
        ),
      );
    } on CancelledException catch (error) {
      _log.info('A look at the channels was cut short: ${error.reason}');
    } finally {
      timer.cancel();
      if (identical(_syncing, cancel)) _syncing = null;
    }
  }

  /// Ends every connection and waits until nothing is being stored any more.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _syncing?.cancel('closing');
    await _status?.cancel();
    await _wakes?.cancel();
    await _catalog?.cancel();
    await Future.wait([
      for (final channel in _channels.values) channel.close(),
    ]);
    _watch.close();
    _presenter.close();
    _questions.close();
    unawaited(_changes.close());
  }

  @override
  List<ChannelView> get channels => [
    for (final channel in _channels.values) channel.view,
  ];

  @override
  Stream<void> get changes => _changes.stream;

  @override
  bool canSend(String channel) => !_isClosed && _outlets.canSend(channel);

  String _why(SendTrouble trouble) => trouble.words(_runtime.say);

  @override
  Future<SendOutcome> send(
    OutgoingMessage message, {
    CancelToken? cancel,
  }) async {
    final target = message.target;
    final channel = _channels[target.channel];
    if (channel == null) {
      return SendRefused(_why(SendTrouble.noChannel));
    }
    try {
      final outcome = await _outlets.run(target, (adapter, cancel) async {
        try {
          if (message.change case final change?) {
            if (!channel.isOfAccount(change)) {
              return SendRefused(_why(SendTrouble.tooLate));
            }
            return adapter is ChannelChanges
                ? await (adapter as ChannelChanges).change(
                    message,
                    cancel: cancel,
                  )
                : SendRefused(_why(SendTrouble.notThere));
          }
          _questions.noteMessage(message);
          return await adapter.send(
            message,
            preview: _presenter.takePreview(message),
            cancel: cancel,
          );
        } on Object catch (error, stack) {
          // Nobody knows how far it got.
          _log.severe(
            '${target.channel} failed to send',
            error.runtimeType,
            stack,
          );
          return SendUncertain(_why(SendTrouble.unexpected));
        }
      }, cancel: cancel);
      if (message.change == null) _presenter.sent(message, outcome);
      if (outcome is SendSucceeded) channel.noteSent();
      return outcome;
    } on ChannelProblem {
      return SendDeferred(_why(SendTrouble.unreachable));
    } on CancelledException {
      return SendDeferred(_why(SendTrouble.interrupted));
    }
  }

  @override
  ({String id, String name})? chatMeant(String channel, String text) =>
      _channels[channel]?.chatMeant(text);

  @override
  Set<String>? idsOf(String channel, {Set<String>? people}) =>
      _channels[channel]?.idsOf(people);

  @override
  Future<List<ChannelGroup>> groupsOf(String channel) =>
      _require(channel).groups();

  @override
  JsonMap settingsOf(String channel) => {
    ...?_channels[channel]?.config.settings,
  };

  @override
  Future<ChannelView> configure(
    String channel, {
    JsonMap settings = const {},
    Map<String, String?> secrets = const {},
    bool canWait = false,
  }) async {
    final managed = _require(channel);
    await managed.configure(settings, secrets, canWait: canWait);
    return managed.view;
  }

  @override
  Future<void> setEnabled(String channel, {required bool enabled}) =>
      _require(channel).setEnabled(enabled: enabled);

  @override
  Stream<ChannelLinkStep> link(
    String channel,
    LinkRequest request, {
    JsonMap settings = const {},
  }) {
    try {
      return _require(channel).link(request, settings);
    } on RuntimeRefusal catch (refusal) {
      return Stream.error(refusal);
    }
  }

  /// Makes a code for a link to the bot of [channel]. Whoever begins the chat
  /// with it, in the next [OwnerLink.lasts] and as the first, becomes an owner. Ask
  /// for it only after the user has confirmed it on the phone, and give it to
  /// nothing but that link.
  ///
  /// `ChannelHub` does not have this on purpose: neither a tool of an agent nor a
  /// client of the gateway can make one.
  String makeOwnerCode(String channel) => _require(channel).makeOwnerCode();

  ManagedChannel _require(String channel) =>
      _channels[channel] ??
      (throw RuntimeRefusal(
        RefusalReason.notFound,
        field: 'channel',
        detail: 'There is no channel "$channel".',
      ));

  @override
  List<SenderRequest> get requests =>
      [for (final channel in _channels.values) ...channel.strangers.requests]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Future<void> decide(
    String requestId, {
    required bool allow,
    bool? isOwner,
  }) async {
    for (final channel in _channels.values) {
      if (await channel.decide(requestId, allow: allow, isOwner: isOwner)) {
        return;
      }
    }
    throw const RuntimeRefusal(
      RefusalReason.notFound,
      field: 'request_id',
      detail: 'This request does not exist any more.',
    );
  }
}
