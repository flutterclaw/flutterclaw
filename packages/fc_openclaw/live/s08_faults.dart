import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';

import 'support.dart';

/// Chats through a bad network: frames get lost, and connections break in the
/// middle of an answer. Needs the scripted model of the test setup.
Future<void> main() => live('a bad network', (lab, checks) async {
  final network = await _BadNetwork.start(lab.address.uri);
  final connection = await lab.owner(
    address: GatewayAddress.parse('ws://127.0.0.1:${network.port}'),
  );
  final sessions = OpenClawOperator(connection).sessions;
  final key = await sessions.create(label: 'Faults ${newUuid()}');
  final chat = sessions.open(key);
  var ends = 0;
  chat.updates.listen((u) => ends += u is ChatRunEnded ? 1 : 0);
  await nextWhere<ChatLoaded>(chat.updates, (_) => true);

  Future<void> ask(String what, void Function() disturb) async {
    ends = 0;
    final epoch = connection.epoch;
    final id = newUuid();
    final ended = nextWhere<ChatRunEnded>(
      chat.updates,
      (u) => u.run.runId == id,
    );
    await chat.send('[[slow]] $what', idempotencyKey: id);
    await nextWhere<ChatRunText>(chat.updates, (u) => u.run.text.length > 20);
    disturb();
    await nextWhere<ChatRunText>(
      chat.updates,
      (u) => connection.epoch > epoch && u.run.text.length > 60,
    );
    final text = chat.runs.single.text;
    await chat.abort(runId: id);
    final run = (await ended).run;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    checks
      ..that('$what: nothing is lost or doubled', _isWhole(text), text)
      ..that('$what: neither is the end', _isWhole(run.text), run.text)
      ..that('$what: it ends once', ends == 1, ends);
  }

  await ask('a lost frame', () => network.framesToLose = 1);
  await ask('a broken connection', network.breakAll);

  // The answer to the message itself gets lost.
  network.breakInsteadOfAnswerTo = 'chat.send';
  final answered = nextWhere<ChatMessageAdded>(
    chat.updates,
    (u) =>
        u.message.role == ChatRole.assistant &&
        u.message.text.contains('hello once'),
  );
  final receipt = await chat.send('hello once');
  await answered;
  final history = await chat.loadOlder(0);
  checks
    ..that('a repeated message is known', receipt.wasRepeated)
    ..that(
      'and is in the chat once',
      history.messages.where((m) => m.text == 'hello once').length == 1,
    );

  await chat.close();
  await connection.close();
  await network.close();
  final owner = await lab.owner();
  await SessionApi(owner).delete(key);
  await owner.close();
});

/// Whether [text] is "word1 word2 ..." without a gap or repetition.
bool _isWhole(String text) {
  final words = text.trim().split(' ');
  // The last one may still be incomplete.
  for (var i = 0; i < words.length - 1; i++) {
    if (words[i] != 'word${i + 1}') return false;
  }
  return words.length > 3;
}

/// Passes WebSocket messages on, except when told not to.
final class _BadNetwork {
  _BadNetwork._(this._server, this._gateway) {
    _server.listen(_serve);
  }

  static Future<_BadNetwork> start(Uri gateway) async => _BadNetwork._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    gateway,
  );

  final HttpServer _server;
  final Uri _gateway;
  final Set<Socket> _phones = {};

  /// How many of the next chat events to swallow.
  int framesToLose = 0;

  /// Breaks the connection when the gateway answers the next request with this
  /// method.
  String? breakInsteadOfAnswerTo;

  int get port => _server.port;

  void breakAll() {
    for (final phone in _phones.toList()) {
      phone.destroy();
    }
  }

  Future<void> close() async {
    breakAll();
    await _server.close(force: true);
  }

  Future<void> _serve(HttpRequest request) async {
    // Keeps the raw socket, to end it without a goodbye.
    final accept = _accept(request.headers.value('Sec-WebSocket-Key')!);
    request.response
      ..statusCode = HttpStatus.switchingProtocols
      ..headers.set('Upgrade', 'websocket')
      ..headers.set('Connection', 'Upgrade')
      ..headers.set('Sec-WebSocket-Accept', accept);
    final raw = await request.response.detachSocket();
    _phones.add(raw);
    final phone = WebSocket.fromUpgradedSocket(raw, serverSide: true);
    final gateway = await WebSocket.connect('$_gateway');
    String? lostId;
    phone.listen(
      (message) {
        gateway.add(message);
        final request = tryDecodeJsonObject('$message') ?? const {};
        if (request.str('method') == breakInsteadOfAnswerTo) {
          breakInsteadOfAnswerTo = null;
          lostId = request.str('id');
        }
      },
      onDone: () {
        _phones.remove(raw);
        gateway.close().ignore();
      },
      onError: (Object _) {},
    );
    gateway.listen(
      (message) {
        if (framesToLose > 0 && '$message'.contains('"event":"chat"')) {
          framesToLose--;
          return;
        }
        final frame = tryDecodeJsonObject('$message') ?? const {};
        if (lostId != null && frame.str('id') == lostId) {
          raw.destroy();
        } else {
          phone.add(message);
        }
      },
      onDone: phone.close,
      onError: (Object _) {},
    );
  }

  /// The answer to a WebSocket handshake, by RFC 6455.
  static String _accept(String key) => base64.encode(
    sha1
        .convert(utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
        .bytes,
  );
}
