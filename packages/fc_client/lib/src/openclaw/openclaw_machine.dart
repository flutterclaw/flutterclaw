import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/agents.dart';
import '../api/asks.dart';
import '../api/chat.dart';
import '../api/chat_handle.dart';
import '../api/fleet.dart';
import '../api/live.dart';
import '../api/machine.dart';
import '../api/models.dart';
import '../api/routines.dart';
import '../api/skills.dart';
import '../api/timeline.dart' show AskState;
import '../ports/managed_machine.dart';
import '../ports/outbox.dart';
import 'chat/chat_session.dart';
import 'chat/chat_settings.dart';
import 'chat/side_questions.dart';
import 'openclaw_asks.dart';
import 'openclaw_catalog.dart';
import 'openclaw_chats.dart';
import 'openclaw_core.dart';
import 'openclaw_examine.dart';
import 'openclaw_feed.dart';
import 'openclaw_lending.dart';
import 'openclaw_routines.dart';
import 'openclaw_sender.dart';
import 'openclaw_sessions.dart';
import 'openclaw_sign_in.dart';
import 'openclaw_skills.dart';

final _log = Logger('client.openclaw.machine');

/// The [MachineFactory] of OpenClaw gateways.
ManagedMachine openClawMachine(MachineRecord record, MachineContext context) =>
    OpenClawMachine(record, context);

/// An OpenClaw gateway.
final class OpenClawMachine implements ManagedMachine {
  OpenClawMachine(
    MachineRecord record,
    MachineContext context, {
    OpenClawSetup setup = const OpenClawSetup(),
  }) : _core = OpenClawCore(record, context, setup) {
    _sender = OpenClawSender(_core, _settings, _sides, isRunning: _isRunning);
    _core
      ..sender = _sender
      ..isBusy = (() => isBusy)
      ..onGateway(_watchRuns);
    _asks = OpenClawAsks(
      record.id,
      clock: setup.clock,
      deviceName: context.deviceName,
    );
    _core.onGateway(_asks.bind);
    _lending = OpenClawLending(_core, _asks.allowedRuns);
  }

  final OpenClawCore _core;
  final ChatSettings _settings = ChatSettings();
  late final OpenClawSender _sender;
  late final OpenClawAsks _asks;
  late final OpenClawLending _lending;
  late final OpenClawSessions _sessions = OpenClawSessions(_core);
  late final OpenClawAgents _agents = OpenClawAgents(_core);
  late final OpenClawModels _models = OpenClawModels(_core, _agents);
  late final OpenClawRoutines _routines = OpenClawRoutines(_core, _agents);
  late final OpenClawSkills _skills = OpenClawSkills(_core);
  late final SideQuestions _sides = SideQuestions(
    _core,
    onSettled: _idleMaybe,
    itemsBeside: (key, runId) => _open.values
        .where((session) => session.ref.chatId == key)
        .firstOrNull
        ?.itemsBeside(runId),
  );
  late final OpenClawChats _chats = OpenClawChats(_core, _sessions);

  final Map<String, OpenClawChatSession> _open = {};
  final Set<OpenClawFeed> _feeds = {};
  StreamSubscription<LinkEvent>? _runs;
  StreamSubscription<ConnectionStatus>? _reconnects;

  /// Chats with a run that goes on.
  final Set<String> _running = {};
  bool _isOnline = true;

  /// How long work of the gateway is worth being awake for without a connection.
  static const Duration _patience = Duration(minutes: 5);

  /// On the monotonic clock. Null while there is a connection.
  Duration? _lostAt;

  @override
  String get id => _core.id;

  @override
  MachineKind get kind => MachineKind.openClaw;

  @override
  Live<MachineInfo> get info => _core.info;

  @override
  Live<MachineLink> get link => _core.link;

  @override
  AgentBook get agents => _agents;

  @override
  ModelBook get models => _models;

  @override
  RoutineBook? get routines =>
      _core.info.value.can(Ability.routines) ? _routines : null;

  @override
  SkillBook? get skills =>
      _core.info.value.can(Ability.skills) ? _skills : null;

  @override
  Live<List<Ask>> get asks => _asks.open;

  @override
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) =>
      _asks.decide(ask, choice);

  @override
  AskState? fateOf(Ask ask) => _asks.fateOf(ask);

  @override
  void answering(QuestionAsk ask) {}

  @override
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) => _asks.answer(ask, answers);

  @override
  ChatFeed chats(ChatFilter filter) {
    late final OpenClawFeed feed;
    feed = OpenClawFeed(
      _core,
      _sessions,
      _asks,
      filter,
      onClosed: () => _feeds.remove(feed),
    );
    _feeds.add(feed);
    return feed;
  }

  @override
  ChatHandle openChat(String agentId, String chatId) {
    final ref = _real(ChatRef(machineId: id, agentId: agentId, chatId: chatId));
    final known = _open.values.where((s) => _real(s.ref) == ref).firstOrNull;
    if (known != null) return known..holders += 1;
    late final OpenClawChatSession session;
    session = OpenClawChatSession(
      (
        core: _core,
        sessions: _sessions,
        asks: _asks,
        agents: _agents.all,
        settings: _settings,
        sides: _sides,
      ),
      ref,
      onClosed: () {
        _open.removeWhere((_, s) => identical(s, session));
        _idleMaybe();
      },
    );
    return _open[ref.chatId] = session;
  }

  @override
  ChatHandle newChat(String agentId) =>
      openChat(agentId, '$unbornPrefix${newUuid()}');

  /// The list can still have the name a chat had before it existed.
  ChatRef _real(ChatRef chat) => _core.context.outbox.refOf(chat).value;

  @override
  Future<void> rename(ChatRef chat, String title) =>
      _chats.rename(_real(chat), title);

  @override
  Future<void> setPinned(ChatRef chat, {required bool pinned}) =>
      _chats.setPinned(_real(chat), pinned: pinned);

  @override
  Future<void> setArchived(ChatRef chat, {required bool archived}) =>
      _chats.setArchived(_real(chat), archived: archived);

  @override
  Future<void> setUnread(ChatRef chat, {required bool unread}) =>
      _chats.setUnread(_real(chat), unread: unread);

  @override
  Future<void> delete(ChatRef chat) => _chats.delete(_real(chat));

  @override
  Future<ChatExport> export(ChatRef chat, {bool withWork = false}) =>
      _chats.export(_real(chat), withWork: withWork);

  @override
  void retry() {
    _core.retry();
    _lending.wake();
  }

  @override
  void wake() {
    _core.wake();
    _lending.wake();
  }

  @override
  Future<void> rest() async {
    await _lending.rest();
    await _core.rest();
  }

  @override
  bool get isBusy =>
      _sender.isBusy ||
      ((_running.isNotEmpty || _sides.isWaiting) && _isWorthWaiting) ||
      _lending.isBusy;

  /// What the gateway works on is worth a connection, but not one that does not
  /// come back.
  bool get _isWorthWaiting {
    final lostAt = _lostAt;
    return lostAt == null || _core.setup.clock.elapsed() - lostAt < _patience;
  }

  @override
  set isForeground(bool value) {
    _core.isForeground = value;
    _lending.isForeground = value;
  }

  @override
  void networkChanged({required bool isOnline}) {
    _isOnline = isOnline;
    _core.networkChanged(isOnline: isOnline);
    _lending.networkChanged(isOnline: isOnline);
  }

  @override
  set name(String value) => _core.name = value;

  bool _isRunning(String sessionKey) =>
      _running.contains(sessionKey) ||
      (_sessions.rows[sessionKey]?.hasActiveRun ?? false);

  /// Which chats have a run, to know whether resting would cut one off.
  void _watchRuns(OpenClawOperator? gateway) {
    unawaited(_runs?.cancel());
    unawaited(_reconnects?.cancel());
    _reconnects = gateway?.connection.statusChanges.listen((status) {
      if (status is ConnectionReady) {
        _lostAt = null;
        unawaited(_checkRuns());
      } else {
        _lostAt ??= _core.setup.clock.elapsed();
      }
    });
    _runs = gateway?.connection.events.listen((received) {
      final event = received.event;
      if (event.name != 'chat') return;
      final key = event.data.str('sessionKey');
      if (key == null || _sides.has(key, event.data.str('runId'))) return;
      switch (event.data.str('state')) {
        case 'delta' || 'status':
          _running.add(key);
        case 'final' || 'error' || 'aborted':
          if (_running.remove(key)) _idleMaybe();
      }
    });
    if (gateway == null) _running.clear();
  }

  /// The end of a run can have been missed while the connection was gone, so
  /// the gateway is asked about each that looked unfinished.
  Future<void> _checkRuns() async {
    for (final key in _running.toList()) {
      final gateway = _core.gateway;
      if (gateway == null || !_core.isReady) return;
      final SessionInfo? row;
      try {
        row = await gateway.sessions.describe(key);
      } on OpenClawException catch (error) {
        // The next connection asks again.
        _log.info('Asking about a run failed: ${error.runtimeType}');
        return;
      }
      if (row != null) _sessions.rows[key] = row;
      if (!(row?.hasActiveRun ?? false) && _running.remove(key)) _idleMaybe();
    }
  }

  void _idleMaybe() {
    if (!isBusy) _core.context.busyChanged();
  }

  @override
  SignIn signIn(SignInWay way, {String? key, OpenBrowser? openBrowser}) =>
      OpenClawSignIn(_core, this, way, key);

  @override
  Future<bool?> hasAnyOf(List<ChatRef> chats) async {
    final telling = [
      for (final chat in chats.map(_real))
        if (_unique.hasMatch(chat.chatId)) chat.chatId,
    ];
    if (telling.isEmpty) return null;
    for (final key in telling) {
      final row = await _core.ask((gateway) => gateway.sessions.describe(key));
      if (row != null) return true;
    }
    return false;
  }

  /// Only such a key belongs to one gateway. `agent:main:main` is everywhere.
  static final RegExp _unique = RegExp('[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-');

  @override
  Future<String?> get pinnedCertificate async =>
      (await _core.secrets.target()).tlsFingerprint;

  @override
  Future<void> signOut() async {
    final gateway = _core.gateway;
    // Taking this phone off the gateway's list needs rights that only a full
    // sign-in has; otherwise its owner removes it there.
    if (gateway != null && _core.isReady) {
      final hello = gateway.connection.hello!;
      if (OperatorScope.covers(hello.auth.scopes, OperatorScope.pairing)) {
        try {
          await gateway.connection.request(
            'device.pair.remove',
            params: {'deviceId': gateway.connection.identity.deviceId},
          );
        } on OpenClawException catch (error) {
          _log.info('Removing this phone failed: ${error.runtimeType}');
        }
      }
    }
    await _core.drop();
    await _core.secrets.forget(const ['operator', 'node']);
  }

  @override
  Stream<Checkup> examine() => examineGateway(_core, isOnline: _isOnline);

  @override
  Future<void> close() async {
    for (final session in _open.values.toList()) {
      session
        ..holders = 1
        ..close();
    }
    for (final feed in _feeds.toList()) {
      feed.close();
    }
    _sides.close();
    _routines.close();
    _skills.close();
    _models.close();
    _agents.close();
    await _lending.close();
    await _core.close();
    await _runs?.cancel();
    await _reconnects?.cancel();
    _sessions.close();
    _asks.close();
  }
}
