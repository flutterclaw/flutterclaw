import 'dart:async';
import 'dart:io';

import 'package:fc_client/src/api/agents.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/hermes/hermes_machine.dart';
import 'package:fc_client/src/outbox/sqlite_outbox.dart';
import 'package:fc_client/src/store/sqlite_memory.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../../hermes/support/rig.dart' show until;
import '../../support/chat_app.dart';

/// The app of a phone with the gateway and the runtime it really uses. Only the
/// model is scripted.
final class PhoneRig {
  PhoneRig._(this.phone);

  static Future<PhoneRig> open({JsonMap config = const {}}) async {
    final rig = PhoneRig._(
      await TestRuntime.open(tearDown: addTearDown, config: config),
    ).._serve();
    addTearDown(() => rig._gateway.close());
    rig._app.start();
    await rig.connected();
    return rig;
  }

  final TestRuntime phone;
  late ClawGateway _gateway;
  late final _Requester _requester = _Requester(() => _gateway);
  late final ChatApp _app = ChatApp(
    dial: (_) async {
      if (isCut) throw const SocketException('Nobody answers');
      return _socket = _Logged(_gateway.connectApp(), this);
    },
    requester: _requester,
  );
  MessageSocket? _socket;

  /// While this is set nobody answers.
  bool isCut = false;
  void Function(String)? log;

  ScriptedModel get model => phone.model;
  SqliteMemory get memory => _app.memory;
  SqliteOutbox get outbox => _app.outbox;
  HermesMachine get machine => _app.machine;
  ChatRef get lastRef => _app.lastRef;

  void _serve() => _gateway = ClawGateway(
    runtime: phone.runtime,
    clients: ClientStore(GatewayDb.memory()),
  );

  /// Ends the app without a warning, and starts it again.
  Future<void> restartApp() async {
    await _app.restart();
    if (!isCut) await connected();
  }

  /// Kills the runtime with everything that is not on disk, and starts it again.
  Future<void> crashServer() async {
    await _gateway.close();
    await phone.crash();
    _serve();
    await drop();
  }

  /// Breaks the connection. The next one follows at once, unless [isCut].
  Future<void> drop() async {
    await _socket?.close(1006);
    machine.retry();
    if (!isCut) await connected();
  }

  Future<void> connected() => _app.connected();

  ChatHandle newChat() => _app.newChat();
  ChatHandle openChat(ChatRef ref) => _app.openChat(ref);

  /// Opens a chat in another app that has never seen it.
  Future<ChatHandle> openElsewhere(ChatRef ref) async {
    final other = ChatApp(
      dial: (_) async => _gateway.connectApp(),
      requester: _requester,
    )..start();
    await other.connected();
    return other.openChat(ref);
  }
}

final class _Requester implements HttpRequester {
  _Requester(this._gateway);

  final ClawGateway Function() _gateway;

  @override
  Future<HttpReply> send(HttpCall call) => _gateway().callFromApp(call);

  @override
  void close() {}
}

/// What somebody sees who watches a chat, and whether that made sense all the
/// time.
final class Viewer {
  Viewer(this.chat) {
    _look(chat.timeline.value);
    final subscription = chat.timeline.changes.listen(_look);
    addTearDown(subscription.cancel);
  }

  final ChatHandle chat;
  int changes = 0;

  /// Every id that was seen, with what it stood for.
  final Map<String, Type> _seen = {};

  List<TimelineItem> get items => chat.timeline.value.items;

  AgentSummary get agent => chat.details.value.agent;

  void _look(Timeline timeline) {
    changes++;
    final ids = [for (final item in timeline.items) item.id];
    expect(ids.toSet(), hasLength(ids.length), reason: 'ids twice in $ids');
    for (final item in timeline.items) {
      expect(
        _seen.putIfAbsent(item.id, () => item.runtimeType),
        item.runtimeType,
        reason: 'The id ${item.id} means something else now',
      );
    }
  }

  /// The chat in few words, such as `me: Hello` and `agent: Hi`.
  List<String> get said => [
    for (final item in items)
      switch (item) {
        UserMessage(:final text, :final send) =>
          'me: $text${send is Sent ? '' : ' (${_stateOf(send)})'}',
        AgentReply(:final text, :final live) =>
          'agent: ${live?.text ?? text}${live == null ? '' : '…'}',
        Work(:final entries, :final isRunning) =>
          'work: ${entries.map(_entry).join(', ')}${isRunning ? '…' : ''}',
        AskItem(:final state) => 'ask: ${state.runtimeType}',
        ChatFailure(:final kind) => 'failure: ${kind.name}',
        ChatNotice(:final kind, :final text) => 'notice: ${kind.name} $text',
        TodoList(:final entries) => 'todos: ${entries.length}',
      },
  ];

  static String _stateOf(SendState state) => switch (state) {
    Queued(isHeld: true) => 'held',
    Queued() => 'queued',
    WaitingForMachine() => 'waiting',
    NotSent(:final trouble) => 'not sent: ${trouble.kind.name}',
    Uncertain() => 'uncertain',
    _ => 'sending',
  };

  static String _entry(WorkEntry entry) => switch (entry) {
    ToolStep(:final tool, :final state) => '$tool ${state.name}',
    Interim(:final text) => '"$text"',
    Thought() => 'thought',
    _ => '${entry.runtimeType}',
  };

  Future<void> sees(List<String> expected) async {
    try {
      await until(
        () =>
            said.length == expected.length &&
            said.join('|') == expected.join('|'),
      );
    } on TestFailure {
      expect(said, expected);
    }
  }
}

final class _Logged implements MessageSocket {
  _Logged(this._inner, this._rig);
  final MessageSocket _inner;
  final PhoneRig _rig;
  @override
  Stream<String> get messages => _inner.messages.map((m) {
    _rig.log?.call('< ${m.length > 700 ? m.substring(0, 700) : m}');
    return m;
  });
  @override
  Future<SocketClose> get done => _inner.done;
  @override
  bool get isOpen => _inner.isOpen;
  @override
  String? get protocol => _inner.protocol;
  @override
  void send(String message) {
    _rig.log?.call('> $message');
    _inner.send(message);
  }

  @override
  Future<void> close([int code = 1000, String reason = '']) =>
      _inner.close(code, reason);
}
