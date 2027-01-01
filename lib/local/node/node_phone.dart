import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart' show Clock, SystemClock;
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart' show MigrationPostponed, WorkLeases;
import 'package:logging/logging.dart';

import '../this_phone.dart';
import 'accounts.dart';
import 'channels.dart';
import 'chat_reminders.dart';
import 'connections.dart';
import 'mail.dart';
import 'media_work.dart';
import 'node_link.dart';
import 'phone_agents.dart';
import 'services.dart';
import 'settings.dart';
import 'shell_commands.dart';
import 'storage/node_storage.dart';
import 'storage/replacing.dart';
import 'triggers.dart';
import 'trouble_of.dart';
import 'voice_calls.dart';
import 'web_search.dart';

final Logger _log = Logger('app.phone');

/// Starts the agent of this phone. It tells how far it is, and at last what the
/// welcome has to show, as a [PhoneReady].
typedef PhoneStart = Future<NodeIsolate> Function(
  void Function(PhoneState state) tell,
);

/// The agents of this phone, which live in an isolate of their own.
///
/// It is made when the app starts and needs [restart] once, for which nothing
/// has to wait. Whatever is asked before the agent works waits for it.
final class NodePhone implements ThisPhone {
  NodePhone({
    required this._start,
    required this._replacing,
    required String version,
    required WorkLeases leases,
    required Future<void> Function(Uri page) browse,
    required Future<void> Function() closeBrowser,
    bool Function()? isOnline,
    Future<int?> Function()? readLinuxBytes,
    this._clock = const SystemClock(),
    PlacePermission? places,
    GoogleSetup? google,
  }) {
    final link = NodeLink(node: _ready, isOnline: isOnline ?? () => true);
    agents = NodeAgents(link);
    accounts = NodeAccounts(link, browse: browse, closeBrowser: closeBrowser);
    channels = NodeChannels(link);
    services = NodeServices(link, browse: browse, closeBrowser: closeBrowser);
    mail = NodeMail(link, google: google);
    webSearch = NodeWebSearch(link);
    mediaWork = NodeMediaWork(link);
    voiceCalls = NodeVoiceCalls(link);
    connections = NodeConnections(link);
    shellCommands = NodeShellCommands(link);
    settings = NodeSettings(link);
    storage = NodeStorage(
      link,
      replacing: _replacing,
      version: version,
      leases: leases,
      startOver: _startOver,
      readLinuxBytes: readLinuxBytes,
    );
    triggers = NodeTriggers(link, places: places);
    chatReminders = NodeChatReminders(link);
  }

  final PhoneStart _start;
  final Clock _clock;
  final Replacing _replacing;

  @override
  late final NodeAgents agents;
  @override
  late final NodeAccounts accounts;
  @override
  late final NodeChannels channels;
  @override
  late final NodeServices services;
  @override
  late final NodeMail mail;
  @override
  late final NodeWebSearch webSearch;
  @override
  late final NodeMediaWork mediaWork;
  @override
  late final NodeVoiceCalls voiceCalls;
  @override
  late final NodeConnections connections;
  @override
  late final NodeShellCommands shellCommands;
  @override
  late final NodeSettings settings;
  @override
  late final NodeStorage storage;
  @override
  late final NodeTriggers triggers;
  @override
  late final NodeChatReminders chatReminders;

  final LiveValue<PhoneState> _state = LiveValue(const PhoneStarting());
  final LiveValue<NodeIsolate?> _node = LiveValue(null);
  Future<void>? _starting;

  /// An agent that ends by itself twice within this time is not started again
  /// at once.
  static const Duration trust = Duration(minutes: 10);

  /// When the agent was started again without being asked for.
  Duration? _revived;

  /// Completed when the attempt to start that is under way has ended. A failure
  /// is a value here: an error would not reach somebody who waits in another
  /// error zone.
  Completer<_Outcome> _attempt = Completer();
  bool _isClosed = false;

  @override
  Live<PhoneState> get state => _state;

  final Mirror<PhoneEnergy> _energy = Mirror(
    const PhoneEnergy(),
    _energies,
    isWorthTelling: (before, after) => before != after,
  );

  @override
  Live<PhoneEnergy> get energy => _energy.live;

  static Stream<PhoneEnergy> _energies(LocalNode node) {
    final energy = node.runtime.energy;
    return mirrored(() {
      final state = energy.state;
      return PhoneEnergy(state.level, state.reason);
    }, [energy.changes]);
  }

  /// The isolate of the agent while it runs, for conversations, which use its
  /// socket and not this class.
  Live<NodeIsolate?> get node => _node;

  Future<NodeIsolate> _ready() async => switch (await _attempt.future) {
    _Works(:final node) => node,
    _Failed(:final trouble) => throw trouble,
  };

  void _conclude(_Outcome outcome) {
    if (_attempt.isCompleted) _attempt = Completer();
    _attempt.complete(outcome);
  }

  Iterable<Mirror<Object?>> get _mirrors => [
    _energy,
    ...agents.mirrors,
    ...accounts.mirrors,
    ...channels.mirrors,
    ...services.mirrors,
    ...mail.mirrors,
    ...webSearch.mirrors,
    ...mediaWork.mirrors,
    ...voiceCalls.mirrors,
    ...connections.mirrors,
    ...settings.mirrors,
    ...storage.mirrors,
    ...chatReminders.mirrors,
  ];

  /// Starts the agent, or ends it and starts it again. [state] tells the
  /// outcome.
  @override
  Future<void> restart() =>
      _starting ??= _run().whenComplete(() => _starting = null);

  @override
  Future<void> startWithoutOldVersion() async {
    await _replacing.beginWithoutOldVersion();
    await _startAfresh();
  }

  /// Like [restart], but never joins a start that has already gone past what is
  /// to be done.
  Future<void> _startAfresh() async {
    while (_starting != null) {
      await _starting;
    }
    await restart();
  }

  Future<void> _startOver() async {
    await _startAfresh();
    if (_state.value case final PhoneBroken broken) {
      throw broken.isStorageFull
          ? storageFull(broken.missingBytes)
          : Trouble(TroubleKind.broken, detail: broken.detail);
    }
  }

  Future<void> _run() async {
    if (_isClosed) return;
    if (_attempt.isCompleted) _attempt = Completer();
    _state.value = const PhoneStarting();
    await _leave();
    NodeIsolate? node;
    var ready = const PhoneReady();
    try {
      node = await _start((state) {
        if (state is PhoneReady) {
          ready = state;
        } else if (!_isClosed) {
          _state.value = state;
        }
      });
      await Future.wait([
        agents.follow(node),
        for (final mirror in _mirrors) mirror.follow(node),
      ]);
      if (_isClosed) return await node.close();
    } on Object catch (error, stack) {
      _log.severe('The agent did not start: ${detailOf(error)}', null, stack);
      await _stopFollowing();
      await node?.close(grace: Duration.zero);
      _break(
        PhoneBroken(
          detailOf(error),
          isStorageFull: isStorageFull(error),
          missingBytes: missingBytesOf(error),
          canStartWithoutOld: error is MigrationPostponed,
        ),
      );
      return;
    }
    _node.value = node;
    _conclude(_Works(node));
    storage.lookForOldVersion(ready.movedIn);
    _state.value = ready;
    unawaited(node.ended.then((_) => _onEnd(node!)));
  }

  void _break(PhoneBroken broken) {
    _conclude(
      _Failed(
        broken.isStorageFull
            ? storageFull(broken.missingBytes)
            : Trouble(TroubleKind.notReady, detail: broken.detail),
      ),
    );
    if (_isClosed) return;
    connections.agentGone();
    _state.value = broken;
  }

  /// The isolate has ended. When nobody wanted that, such as when the system had
  /// no memory left for it, the agent starts again: messengers and routines count
  /// on it, and often nobody is looking. It does so only once in a while, because
  /// what has ended it may end it again.
  void _onEnd(NodeIsolate node) {
    if (!identical(_node.value, node)) return;
    _log.severe('The agent has ended');
    _node.value = null;
    final now = _clock.elapsed();
    if (_revived case final before? when now - before < trust) {
      unawaited(_stopFollowing());
      return _break(const PhoneBroken('The agent has ended.'));
    }
    _revived = now;
    unawaited(restart());
  }

  /// Ends the agent that runs, if one does.
  Future<void> _leave({Duration grace = const Duration(seconds: 3)}) async {
    final node = _node.value;
    // From here on its end is wanted.
    _node.value = null;
    await _stopFollowing();
    await node?.close(grace: grace);
  }

  Future<void> _stopFollowing() => Future.wait([
    agents.stop(),
    for (final mirror in _mirrors) mirror.stop(),
  ]);

  // The life of the app

  /// The system is about to freeze the app. Completes when everybody who is
  /// connected knows.
  Future<void> suspend() => _tell((node) => node.suspend());

  /// The app is on the screen again. An agent that could not start gets another
  /// chance: the phone may be unlocked by now, or have space again.
  Future<void> resume() =>
      _state.value is PhoneBroken ? restart() : _tell(_resuming);

  /// Nothing is written while the agents rest, so nobody else would notice that
  /// the user has made space.
  static Future<void> _resuming(LocalNode node) async {
    await node.resume();
    node.runtime.data.check();
  }

  /// The phone joined or left a network.
  Future<void> networkChanged() => _tell((node) => node.networkChanged());

  /// The next news must not wait for ever for these. Closing a connection whose
  /// other side is gone takes some seconds.
  static const Duration _patience = Duration(seconds: 10);

  Future<void> _tell(Future<void> Function(LocalNode node) news) async {
    final node = _node.value;
    if (node == null) return;
    try {
      await node.run(news).timeout(_patience);
    } on RemoteGone {
      // It is ending, so there is nothing left to tell it.
    } on TimeoutException {
      _log.warning('The agent does not say that it has followed');
    } on Object catch (error, stack) {
      _log.warning('The agent did not follow: ${detailOf(error)}', null, stack);
    }
  }

  /// Ends the agent for good. For tests; an app is ended by the system.
  Future<void> close({Duration grace = Duration.zero}) async {
    if (_isClosed) return;
    _isClosed = true;
    await _starting;
    await _leave(grace: grace);
    _conclude(
      const _Failed(
        Trouble(TroubleKind.notReady, detail: 'The agent was closed.'),
      ),
    );
    agents.close();
    for (final mirror in _mirrors) {
      mirror.close();
    }
    storage.close();
    _state.close();
    _node.close();
  }
}

sealed class _Outcome {
  const _Outcome();
}

final class _Works extends _Outcome {
  const _Works(this.node);

  final NodeIsolate node;
}

final class _Failed extends _Outcome {
  const _Failed(this.trouble);

  final Trouble trouble;
}
