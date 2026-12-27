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
import '../ports/managed_machine.dart';
import '../ports/outbox.dart';
import 'chat/chat_session.dart';
import 'chat/chat_settings.dart';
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
    _sender = OpenClawSender(_core, _settings, isRunning: _isRunning);
    _core
      ..sender = _sender
      ..isBusy = (() => isBusy)
      ..onGateway(_watchRuns);
    _asks = OpenClawAsks(record.id, clock: setup.clock);
    _core.onGateway(_asks.bind);
    _lending = OpenClawLending(_core);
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
  late final OpenClawChats _chats = OpenClawChats(_core, _sessions);

  final Map<String, OpenClawChatSession> _open = {};
  final Set<OpenClawFeed> _feeds = {};
  StreamSubscription<LinkEvent>? _runs;

  /// Chats with a run that goes on.
  final Set<String> _running = {};
  bool _isOnline = true;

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
    final ref = ChatRef(machineId: id, agentId: agentId, chatId: chatId);
    final known = _open.values.where((s) => s.ref == ref).firstOrNull;
    if (known != null) return known..holders += 1;
    late final OpenClawChatSession session;
    session = OpenClawChatSession(
      (
        core: _core,
        sessions: _sessions,
        asks: _asks,
        agents: _agents.all,
        settings: _settings,
      ),
      ref,
      onClosed: () {
        _open.removeWhere((_, s) => identical(s, session));
        _idleMaybe();
      },
    );
    return _open[chatId] = session;
  }

  @override
  ChatHandle newChat(String agentId) =>
      openChat(agentId, '$unbornPrefix${newUuid()}');

  @override
  Future<void> rename(ChatRef chat, String title) => _chats.rename(chat, title);

  @override
  Future<void> setPinned(ChatRef chat, {required bool pinned}) =>
      _chats.setPinned(chat, pinned: pinned);

  @override
  Future<void> setArchived(ChatRef chat, {required bool archived}) =>
      _chats.setArchived(chat, archived: archived);

  @override
  Future<void> setUnread(ChatRef chat, {required bool unread}) =>
      _chats.setUnread(chat, unread: unread);

  @override
  Future<void> delete(ChatRef chat) => _chats.delete(chat);

  @override
  Future<ChatExport> export(ChatRef chat) => _chats.export(chat);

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
  bool get isBusy => _sender.isBusy || _running.isNotEmpty || _lending.isBusy;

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
    _runs = gateway?.connection.events.listen((received) {
      final event = received.event;
      if (event.name != 'chat') return;
      final key = event.data.str('sessionKey');
      if (key == null) return;
      switch (event.data.str('state')) {
        case 'delta' || 'status':
          _running.add(key);
        case 'final' || 'error' || 'aborted':
          if (_running.remove(key)) _idleMaybe();
      }
    });
    if (gateway == null) _running.clear();
  }

  void _idleMaybe() {
    if (!isBusy) _core.context.busyChanged();
  }

  @override
  SignIn signIn(SignInWay way, {String? key, OpenBrowser? openBrowser}) =>
      OpenClawSignIn(_core, this, way, key);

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
    _routines.close();
    _skills.close();
    _models.close();
    _agents.close();
    await _lending.close();
    await _core.close();
    await _runs?.cancel();
    _sessions.close();
    _asks.close();
  }
}
