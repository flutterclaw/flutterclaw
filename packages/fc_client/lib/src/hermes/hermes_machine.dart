import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' hide ApprovalChoice;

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
import '../finder/private_sockets.dart';
import '../ports/managed_machine.dart';
import '../ports/outbox.dart';
import 'access.dart';
import 'asks/ask_book.dart';
import 'awaited_turns.dart';
import 'books/books.dart';
import 'chats/chat_directory.dart';
import 'credentials.dart';
import 'examine.dart';
import 'info.dart';
import 'lending.dart';
import 'line.dart';
import 'machine_chats.dart';
import 'open_chats.dart';

/// A Hermes server, on another machine or on this phone.
///
/// Both are spoken to in the same way. The one on the phone needs no network
/// and no sign-in, and stays connected while the app runs.
final class HermesMachine implements ManagedMachine {
  /// A server elsewhere, at `record.address`. Fits [MachineFactory].
  factory HermesMachine.remote(
    MachineRecord record,
    MachineContext context, {
    Clock clock = const SystemClock(),
    HttpClient Function()? httpClient,
    ReconnectPolicy? reconnect,
  }) {
    final shell = LentShell();
    final address = GatewayAddress.parse(record.address);
    HttpClient newClient() => httpClient?.call() ?? clientFor(address.base);
    final remote = HermesRemote(
      address: address,
      credentials: KeyCredentialStore(context.keys),
      identity: HermesClientIdentity(version: context.appVersion),
      device: context.loans == null ? null : shell,
      reconnect: reconnect,
      clock: clock,
      httpClient: newClient(),
    );
    return HermesMachine._(
      record,
      context,
      connection: remote.connection,
      api: remote.api,
      remote: remote,
      shell: shell,
      newClient: newClient,
      clock: clock,
    );
  }

  /// The server on this phone, reached over [dial] and [requester] without a
  /// network.
  ///
  /// The app can pass its own books, which call into the runtime instead of
  /// going over the protocol.
  factory HermesMachine.phone(
    MachineRecord record,
    MachineContext context, {
    required HermesDial dial,
    required HttpRequester requester,
    AgentBook? agents,
    ModelBook? models,
    RoutineBook? routines,
    SkillBook? skills,
    Clock clock = const SystemClock(),
  }) => HermesMachine._(
    record,
    context,
    connection: HermesConnection(
      dial: dial,
      identity: HermesClientIdentity(version: context.appVersion),
      needsNetwork: false,
      clock: clock,
    ),
    api: HermesApi(BufferedTransport(requester)),
    shell: LentShell(),
    clock: clock,
    agents: agents,
    models: models,
    routines: routines,
    skills: skills,
  );

  HermesMachine._(
    this._record,
    this._context, {
    required this._connection,
    required HermesApi api,
    required this._shell,
    required this._clock,
    this._remote,
    this._newClient = HttpClient.new,
    AgentBook? agents,
    ModelBook? models,
    RoutineBook? routines,
    SkillBook? skills,
  }) {
    final address = _remote?.address;
    _line = HermesLine(
      connection: _connection,
      api: api,
      address: address,
      hadSignedIn: () => _access.hadSignedIn,
    );
    _access = HermesAccess(
      line: _line,
      memory: _context.memory,
      machineId: id,
      remote: _remote,
      clock: _clock,
    );
    _info = InfoBook(
      line: _line,
      memory: _context.memory,
      machineId: id,
      fallbackName: address?.base.host ?? _context.deviceName,
      userName: _record.name,
      asksForHost: _remote != null,
    );
    _books = HermesBooks(
      line: _line,
      memory: _context.memory,
      clock: _clock,
      machineId: id,
      agents: agents,
      models: models,
      routines: routines,
      skills: skills,
    );
    _asks = AskBook(
      line: _line,
      chatRefOf: _chatRefOf,
      onSessionsChanged: (ids) => _directory.store.touchSessions(ids),
      clock: _clock,
    );
    _directory = ChatDirectory(
      line: _line,
      machineId: id,
      outbox: _context.outbox,
      memory: _context.memory,
      profiles: _books.profiles,
      needsAnswer: _asks.needsAnswer,
      onWaiting: _asks.setWaiting,
      clock: _clock,
    );
    _awaited = AwaitedTurns(
      _line,
      onChanged: _busyMayHaveChanged,
      clock: _clock,
    );
    _chats = openChatsOf(
      machineId: id,
      line: _line,
      asks: _asks,
      memory: _context.memory,
      outbox: _context.outbox,
      clock: _clock,
    );
    _shell.onActivity = _busyMayHaveChanged;
    if (_context.loans case final loans? when _remote != null) {
      _lending = Lending(
        loans: loans,
        machineId: id,
        api: api,
        connection: _connection,
        shell: _shell,
        keys: _context.keys,
        clock: _clock,
        onActivity: _busyMayHaveChanged,
        onWarning: (warning) => _info.warning = warning,
      );
    }
    _states = _connection.states.listen(_onState);
    _frames = _connection.frames.listen(_onFrame);
  }

  final MachineRecord _record;
  final MachineContext _context;
  final HermesConnection _connection;
  final LentShell _shell;
  final Clock _clock;

  /// Null for the server on this phone.
  final HermesRemote? _remote;
  final HttpClient Function() _newClient;

  late final HermesLine _line;
  late final InfoBook _info;
  late final HermesAccess _access;
  late final HermesBooks _books;
  late final AskBook _asks;
  late final ChatDirectory _directory;
  late final AwaitedTurns _awaited;
  late final MachineChats _chats;
  Lending? _lending;

  late final StreamSubscription<HermesConnectionState> _states;
  late final StreamSubscription<HermesFrame> _frames;
  Future<void>? _greeting;
  bool _isUp = false;
  bool _isOnline = true;
  bool _isForeground = true;
  bool _wasBusy = false;
  bool _isClosed = false;

  @override
  String get id => _record.id;

  @override
  MachineKind get kind => _record.kind;

  @override
  Live<MachineInfo> get info => _info.info;

  @override
  Live<MachineLink> get link => _access.link;

  @override
  AgentBook get agents => _books.agents;

  @override
  ModelBook get models => _books.models;

  @override
  RoutineBook get routines => _books.routines;

  @override
  SkillBook get skills => _books.skills;

  @override
  Live<List<Ask>> get asks => _asks.all;

  @override
  set name(String value) => _info.userName = value.isEmpty ? null : value;

  ChatRef _chatRefOf(String sessionId) =>
      _directory.store.refOf(sessionId) ??
      ChatRef(
        machineId: id,
        agentId: _line.leases.profileOf(sessionId) ?? _books.profiles().first,
        chatId: sessionId,
      );

  void _onState(HermesConnectionState state) {
    _access.publish();
    final isUp = state is HermesConnected;
    if (isUp == _isUp) return;
    _isUp = isUp;
    if (state is HermesConnected) {
      _cameUp(state.ready);
    } else {
      _wentDown();
    }
  }

  void _cameUp(HermesReady ready) {
    _awaited.connected();
    _context.outbox.attach(id, _awaited.track(_chats.sender));
    _greeting = _info.connected(ready);
    _directory.connected();
    _asks.reconnected();
    _books.connected();
    unawaited(_readAgents());
    unawaited(_lending?.apply());
  }

  Future<void> _readAgents() async {
    final before = _books.profiles();
    await _books.readAgents();
    // Lists and live sessions are read per profile.
    final isSame = const ListEquality<String>().equals;
    if (_isUp && !isSame(before, _books.profiles())) _directory.connected();
  }

  void _wentDown() {
    _context.outbox.detach(id);
    _awaited.connectionLost();
    _directory.disconnected();
    _asks.connectionLost();
  }

  void _onFrame(HermesFrame frame) {
    final event = frame.event;
    if (event is ChangedEvent) _books.changed(event.topic);
  }

  @override
  void wake() {
    if (!_isClosed) _access.wake();
  }

  @override
  Future<void> rest() async {
    // The phone's own server is always connected while the app runs.
    if (_remote == null || _isClosed) return;
    _awaited.giveUp();
    await _access.rest();
  }

  @override
  void retry() {
    if (!_isClosed) _access.retry();
  }

  @override
  bool get isBusy =>
      _awaited.isBusy || _shell.isWorking || (_lending?.isWorking ?? false);

  void _busyMayHaveChanged() {
    if (_isClosed) return;
    final busy = isBusy;
    if (busy == _wasBusy) return;
    _wasBusy = busy;
    _watchClosely();
    if (!busy) _context.busyChanged();
  }

  /// Nothing is sent while nothing happens and nobody looks.
  void _watchClosely() => _connection.isAttentive = _isForeground || _wasBusy;

  @override
  set isForeground(bool value) {
    _isForeground = value;
    _connection.isForeground = value;
    _watchClosely();
    if (value) {
      // Requests may have come while nobody was looking.
      if (_isUp) _directory.look();
      unawaited(_lending?.look());
    }
  }

  @override
  void networkChanged({required bool isOnline}) {
    _isOnline = isOnline;
    _connection.networkChanged(isOnline: isOnline);
  }

  @override
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) =>
      _asks.decide(ask, choice);

  @override
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) => _asks.answer(ask, answers);

  @override
  ChatFeed chats(ChatFilter filter) => _directory.feed(filter);

  @override
  ChatHandle openChat(String agentId, String chatId) => _chats.open(
    ChatRef(machineId: id, agentId: agentId, chatId: chatId),
    _books.agent(agentId),
  );

  @override
  ChatHandle newChat(String agentId) =>
      openChat(agentId, '$unbornPrefix${newUuid()}');

  /// The list can still have the name a chat had before it existed.
  ChatRef _real(ChatRef chat) => _context.outbox.refOf(chat).value;

  @override
  Future<void> rename(ChatRef chat, String title) =>
      _directory.actions.rename(_real(chat), title);

  @override
  Future<void> setPinned(ChatRef chat, {required bool pinned}) =>
      _directory.actions.setPinned(_real(chat), pinned: pinned);

  @override
  Future<void> setArchived(ChatRef chat, {required bool archived}) =>
      _directory.actions.setArchived(_real(chat), archived: archived);

  @override
  Future<void> setUnread(ChatRef chat, {required bool unread}) =>
      _directory.actions.setUnread(_real(chat), unread: unread);

  @override
  Future<void> delete(ChatRef chat) => _directory.actions.delete(_real(chat));

  @override
  Future<ChatExport> export(ChatRef chat) =>
      _directory.actions.export(_real(chat));

  @override
  SignIn signIn(SignInWay way, {String? key, OpenBrowser? openBrowser}) =>
      _access.signIn(
        way,
        key: key,
        openBrowser: openBrowser,
        greeted: () async => _greeting,
        done: () => SignInDone(this),
      );

  @override
  Future<void> signOut() async {
    if (_remote == null) return;
    await _lending?.withdrawAll();
    await _access.signOut();
  }

  @override
  Stream<Checkup> examine() => examineHermes(
    _line,
    remote: _remote,
    isOnline: () => _isOnline,
    checkConnection: _access.check,
    userAgent: 'FlutterClaw/${_context.appVersion}',
    newClient: _newClient,
  );

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await _states.cancel();
    await _frames.cancel();
    _context.outbox.detach(id);
    await _chats.close();
    await _directory.close();
    await _asks.close();
    await _awaited.close();
    await _lending?.close();
    _books.close();
    _info.close();
    _access.close();
    _line.leases.clear();
    if (_remote case final remote?) {
      await remote.close();
    } else {
      await _connection.close();
    }
  }
}
