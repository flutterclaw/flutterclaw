import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What the model does with one question.
typedef Turn = Future<void> Function(ModelReply reply);

/// A server of the user that speaks like OpenAI, with one model. What it does is
/// decided by the last message it is sent.
final class ModelServer {
  ModelServer._(this._server) {
    _server.listen((request) => unawaited(_answer(request)));
  }

  /// On a free port, unless it has to be [port].
  static Future<ModelServer> start({int port = 0}) async =>
      ModelServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, port));

  static const model = 'test-model';
  static const key = 'test-key';

  final HttpServer _server;

  /// By a part of the last message. Everything else is answered with "ok".
  final Map<String, Turn> turns = {};

  /// What it calls a chat, by a part of the first message. Everything else is
  /// "ok" as well.
  final Map<String, String> titles = {};
  final List<String> asked = [];

  /// Requests without the key.
  int refused = 0;

  /// Hears what is asked for, and when the answer is complete.
  void Function(String line)? log;

  String get address => 'http://127.0.0.1:${_server.port}/v1';

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    final body = await utf8.decodeStream(request);
    log?.call('asked for ${request.uri.path}');
    if (request.headers.value('authorization') != 'Bearer $key') {
      refused++;
      return _json(response, 401, {
        'error': {'message': 'Wrong key'},
      });
    }
    switch (request.uri.path) {
      case '/v1/models':
        return _json(response, 200, {
          'object': 'list',
          'data': [
            {'id': model, 'object': 'model'},
          ],
        });
      case '/v1/chat/completions':
        return _talk(response, jsonDecode(body) as Map<String, Object?>);
      default:
        return _json(response, 404, {
          'error': {'message': 'Not found'},
        });
    }
  }

  Future<void> _json(HttpResponse response, int status, Object body) {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    return response.close();
  }

  Future<void> _talk(HttpResponse response, Map<String, Object?> body) async {
    final messages = (body['messages']! as List).cast<Map<String, Object?>>();
    final content = messages.last['content'];
    final last = jsonEncode(content);
    // Without tools it is a title or a summary.
    final isTurn = body['tools'] is List;
    if (isTurn) asked.add(last);
    response
      ..headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      )
      ..bufferOutput = false;
    final reply = ModelReply._(response, content is String ? content : last);
    T? fitting<T>(Map<String, T> answers) =>
        answers.entries.where((it) => last.contains(it.key)).firstOrNull?.value;
    final title = isTurn ? null : fitting(titles);
    final turn = isTurn ? fitting(turns) : null;
    final what = isTurn ? 'a turn' : 'a title or a summary';
    log?.call('begins with $what: $last');
    try {
      await (turn ?? (reply) => reply.say(title ?? 'ok'))(reply);
      await reply._end();
      log?.call('ended $what');
      // The app has gone, which is what some tests are about.
    } on IOException {
      log?.call('could not end $what');
      return;
    }
  }
}

final class ModelReply {
  ModelReply._(this._response, this.asked);

  final HttpResponse _response;

  /// The last message.
  final String asked;
  bool _calls = false;

  Future<void> say(String text) => _send({'content': text});

  Future<void> call(String tool, Map<String, Object?> arguments) {
    _calls = true;
    return _send({
      'tool_calls': [
        {
          'index': 0,
          'id': 'call-1',
          'type': 'function',
          'function': {'name': tool, 'arguments': jsonEncode(arguments)},
        },
      ],
    });
  }

  Future<void> _send(Map<String, Object?> delta, {String? end}) {
    final chunk = jsonEncode({
      'id': 'reply',
      'object': 'chat.completion.chunk',
      'model': ModelServer.model,
      'choices': [
        {'index': 0, 'delta': delta, 'finish_reason': end},
      ],
    });
    _response.write('data: $chunk\n\n');
    return _response.flush();
  }

  Future<void> _end() async {
    await _send(const {}, end: _calls ? 'tool_calls' : 'stop');
    _response.write('data: [DONE]\n\n');
    await _response.close();
  }
}
