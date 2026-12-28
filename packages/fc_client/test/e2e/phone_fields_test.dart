/// The gateway of this app says more than Hermes, and `hermes.md` promises that
/// it goes without. So the app has to show the same when nothing of it arrives.
library;

import 'dart:convert';

import 'package:fc_client/src/api/asks.dart';
import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolResult, ToolRisk;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import '../support/chat_app.dart';
import '../support/viewer.dart';

void main() {
  late TestRuntime phone;
  late ClawGateway gateway;
  late _Fieldless fieldless;

  setUp(() async {
    phone = await TestRuntime.open(tearDown: addTearDown);
    phone.runtime.tools
      ..register(FakeTool('works'))
      ..register(FakeTool('send_mail', risk: ToolRisk.outbound))
      ..register(
        FakeTool(
          'fails',
          // A Hermes server tells it with this word and nothing else.
          handler: (_, _) async =>
              const ToolResult.error('Error: No such file'),
        ),
      );
    gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    addTearDown(gateway.close);
    fieldless = _Fieldless(gateway);
  });

  Future<ChatApp> app() async {
    final app = ChatApp(
      dial: (_) async => fieldless.connect(),
      requester: fieldless,
    )..start();
    await app.connected();
    return app;
  }

  /// What a chat shows that was opened now.
  Future<List<String>> loaded(ChatRef ref) async {
    final viewer = Viewer((await app()).openChat(ref));
    await until(
      () => viewer.chat.timeline.value.state == TimelineState.current,
    );
    return viewer.said;
  }

  test('a chat looks the same, watched and loaded', () async {
    final chat = (await app()).newChat();
    final viewer = Viewer(chat);
    void say(String text) => chat.send(ChatMessage(text: text));
    Future<void> isDone() => until(() => !chat.details.value.isRunning);

    phone.model
      ..calls('works', const {}, 'Let me look.')
      ..calls('fails')
      ..says('It is not there.');
    say('Look');
    await viewer.sees([
      'me: Look',
      'work: "Let me look.", works done, fails failed',
      'agent: It is not there.',
    ]);
    await isDone();
    final ref = chat.details.value.ref!;
    expect(await loaded(ref), viewer.said);

    // Two turns with the same words, one of which was stopped.
    phone.model.hangs();
    say('Again');
    await until(() => chat.details.value.isRunning);
    await chat.stop();
    await isDone();
    phone.model
      ..calls('send_mail')
      ..says('Sent.');
    say('Again');
    await until(() => viewer.items.lastOrNull is AskItem);
    final ask = viewer.items.last as AskItem;
    await chat.decide(ask.ask as ApprovalAsk, ApprovalChoice.once);
    await until(() => viewer.said.last == 'agent: Sent.');
    await isDone();
    expect(viewer.said, contains('ask: AskAnswered'));

    final ids = [for (final item in viewer.items) item.id];
    expect(ids.toSet(), hasLength(ids.length));
    expect(await loaded(ref), [
      for (final line in viewer.said)
        if (!line.startsWith('ask:')) line,
    ]);
    expect(fieldless.removed, {
      'turn_id',
      'is_error',
      'user_row_id',
      'reason',
      'choice',
      'answered_by', //
    });
  });

  test('a voice note has its words when the turn is over', () async {
    phone.host.hears = 'Water the ficus.';
    phone.model.says('I will.');
    await phone.ask('Hello');
    phone.model.says('Fine.');
    final chat = (await app()).openChat(
      ChatRef(machineId: 'phone', agentId: 'default', chatId: phone.sessionId),
    );
    final viewer = Viewer(chat);
    await viewer.sees(['me: Hello', 'agent: I will.']);
    final note = await phone.runtime.media.import(
      Stream.value(latin1.encode('OggS')),
      name: 'voice.ogg',
      mimeType: 'audio/ogg',
    );
    await phone.ask('', attachments: [note.asVoiceNote()]);
    await viewer.sees([
      'me: Hello',
      'agent: I will.',
      'me: Water the ficus.',
      'agent: Fine.',
    ]);
    expect(fieldless.removed, contains('message.updated'));
  });
}

/// The way to a gateway that takes everything off that Hermes does not have.
final class _Fieldless implements HttpRequester {
  _Fieldless(this._gateway);

  static const Map<String, Set<String>> _ofEvents = {
    'message.start': {'user_row_id'},
    'status.update': {'waits_for', 'retry_at'},
    'approval.settled': {'reason', 'choice', 'answered_by'},
    'clarify.settled': {'reason', 'choice', 'answered_by'},
  };
  static const Set<String> _ofRows = {'turn_id', 'is_error', 'row_kind'};

  final ClawGateway _gateway;

  /// What there was to take off.
  final Set<String> removed = {};

  MessageSocket connect() => _FieldlessSocket(_gateway.connectApp(), this);

  void _strip(JsonMap json, Set<String> names) {
    for (final name in names) {
      if (json.containsKey(name)) removed.add(name);
      json.remove(name);
    }
  }

  /// Null when all of [frame] is ours.
  String? frame(String frame) {
    final json = jsonDecode(frame) as JsonMap;
    final event = json.object('params');
    if (json['method'] == 'event' && event != null) {
      if (event['type'] == 'message.updated') {
        removed.add('message.updated');
        return null;
      }
      _strip(event.object('payload') ?? {}, _ofEvents[event['type']] ?? {});
    }
    if (json.object('result') case final result?) {
      if (result.containsKey('messages')) _strip(result, {'turn_id'});
      _rows(result);
    }
    return jsonEncode(json);
  }

  void _rows(JsonMap json) {
    for (final row in json.objects('messages')) {
      _strip(row, _ofRows);
    }
  }

  @override
  Future<HttpReply> send(HttpCall call) async {
    final reply = await _gateway.callFromApp(call);
    if (!call.path.endsWith('/messages') || reply.status != 200) {
      return reply;
    }
    final json = reply.json as JsonMap;
    _rows(json);
    return HttpReply.json(json);
  }

  @override
  void close() {}
}

final class _FieldlessSocket implements MessageSocket {
  _FieldlessSocket(this._socket, this._way);

  final MessageSocket _socket;
  final _Fieldless _way;

  @override
  late final Stream<String> messages = _socket.messages
      .map(_way.frame)
      .where((frame) => frame != null)
      .cast<String>();

  @override
  Future<SocketClose> get done => _socket.done;

  @override
  bool get isOpen => _socket.isOpen;

  @override
  String? get protocol => _socket.protocol;

  @override
  void send(String message) => _socket.send(message);

  @override
  Future<void> close([int code = 1000, String reason = '']) =>
      _socket.close(code, reason);
}
