import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/adapter/service_client.dart';
import 'package:fc_channels/src/telegram/telegram_adapter.dart';
import 'package:fc_channels/src/telegram/telegram_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

const token = '123456789:AAHfake-token_for-tests-only-0000000';

/// One request the fake server saw.
final class Call {
  Call(this.method, this.params, this.body);

  final String method;

  /// JSON body, or the text fields of a multipart body.
  final JsonMap params;
  final Uint8List body;

  String get raw => latin1.decode(body);
}

/// How the fake answers one request.
final class Answer {
  const Answer(this.status, this.json, {this.drop = false});

  Answer.ok(Object? result) : this(200, {'ok': true, 'result': result});

  Answer.error(int code, String description, {int? retryAfter, int? migrateTo})
    : this(code, {
        'ok': false,
        'error_code': code,
        'description': description,
        'parameters': withoutNulls({
          'retry_after': retryAfter,
          'migrate_to_chat_id': migrateTo,
        }),
      });

  /// The connection breaks after the request was read.
  const Answer.drop() : this(0, null, drop: true);

  final int status;
  final Object? json;
  final bool drop;
}

/// A Bot API on the loopback interface that confirms updates as the real one
/// does.
final class FakeTelegram {
  FakeTelegram._(this._server);

  static Future<FakeTelegram> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeTelegram._(server);
    server.listen(fake._handle);
    return fake;
  }

  final HttpServer _server;
  final List<Call> calls = [];

  /// Updates the bot has not confirmed yet.
  final List<JsonMap> queue = [];

  /// Answers to use once, in order, by method.
  final Map<String, List<Answer>> script = {};

  /// Contents by `file_path`.
  final Map<String, List<int>> files = {};

  /// Every connection breaks after the request was read.
  bool isBroken = false;
  final Completer<void> _closed = Completer();
  Completer<void> _arrived = Completer();
  int _messageId = 100;

  String get url => 'http://${_server.address.host}:${_server.port}';

  List<Call> of(String method) => [
    for (final call in calls)
      if (call.method == method) call,
  ];

  void push(JsonMap update) {
    queue.add(update);
    endWait();
  }

  /// Answers the requests that wait, as if their time was over.
  void endWait() {
    _arrived.complete();
    _arrived = Completer();
  }

  void answer(String method, Answer answer) =>
      script.putIfAbsent(method, () => []).add(answer);

  Future<void> close() async {
    if (_closed.isCompleted) return;
    _closed.complete();
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final body = BytesBuilder();
    try {
      await request.forEach(body.add);
    } on HttpException {
      // The bot was closed in the middle of its request.
      return;
    }
    final bytes = body.takeBytes();
    final path = request.uri.pathSegments;
    if (path.first == 'file') {
      final content = files[path.skip(2).join('/')];
      if (content == null) {
        request.response.statusCode = 404;
      } else {
        request.response.add(content);
      }
      await request.response.close();
      return;
    }
    final method = path.last;
    final type = request.headers.contentType;
    final params = type?.mimeType == 'multipart/form-data'
        ? _fields(latin1.decode(bytes), type!.parameters['boundary']!)
        : tryDecodeJsonObject(utf8.decode(bytes)) ?? <String, Object?>{};
    calls.add(Call(method, params, bytes));
    final scripted = script[method];
    final answer = scripted != null && scripted.isNotEmpty
        ? scripted.removeAt(0)
        : await _default(method, params);
    if (answer == null) return;
    if (answer.drop || isBroken) {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    request.response
      ..statusCode = answer.status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(answer.json));
    await request.response.close();
  }

  Future<Answer?> _default(String method, JsonMap params) async {
    switch (method) {
      case 'getMe':
        return Answer.ok({
          'id': 999,
          'is_bot': true,
          'first_name': 'Claw',
          'username': 'claw_bot',
        });
      case 'getUpdates':
        final offset = params.integer('offset') ?? 0;
        queue.removeWhere((update) => update.integer('update_id')! < offset);
        if (queue.isEmpty && (params.integer('timeout') ?? 0) > 0) {
          await Future.any([_arrived.future, _closed.future]);
          if (_closed.isCompleted) return null;
        }
        return Answer.ok([...queue]);
      case 'getWebhookInfo':
        return Answer.ok({'url': ''});
      case 'getFile':
        return Answer.ok({
          'file_id': params['file_id'],
          'file_path': 'docs/${params['file_id']}',
        });
      case 'editMessageText':
        return Answer.ok({'message_id': params.integer('message_id')});
      default:
        return method.startsWith('send') && method != 'sendChatAction'
            ? Answer.ok({'message_id': _messageId++})
            : Answer.ok(true);
    }
  }

  static JsonMap _fields(String body, String boundary) => {
    for (final part in body.split('--$boundary'))
      if (RegExp(r'form-data; name="([^"]+)"\r\n\r\n([\s\S]*)\r\n$')
              .firstMatch(part)
          case final match?)
        match[1]!: utf8.decode(latin1.encode(match[2]!)),
  };
}

/// What the core would be.
final class FakeLink implements ChannelLink {
  FakeLink({Map<String, String>? memory}) : memory = memory ?? {};

  /// Survives a "restart" when handed to the next link.
  final Map<String, String> memory;
  final List<ChannelEvent> events = [];
  final List<ChannelAccount> accounts = [];

  /// Runs before an event counts as stored; throwing refuses it.
  Future<void> Function(ChannelEvent event)? onReceive;
  final Completer<void> _connected = Completer();
  final List<(int, Completer<void>)> _waiting = [];

  Future<void> get isConnected => _connected.future;

  /// Completes when [count] events were stored.
  Future<void> stored(int count) {
    final done = Completer<void>();
    _waiting.add((count, done));
    _wake();
    return done.future.timeout(const Duration(seconds: 5));
  }

  void _wake() {
    for (final (count, done) in _waiting) {
      if (events.length >= count && !done.isCompleted) done.complete();
    }
  }

  @override
  void limited(ChannelProblem? problem) {}

  @override
  void connected(ChannelAccount account) {
    accounts.add(account);
    if (!_connected.isCompleted) _connected.complete();
  }

  @override
  Future<void> receive(ChannelEvent event) async {
    await onReceive?.call(event);
    events.add(event);
    _wake();
  }

  @override
  String? recall(String key) => memory[key];

  @override
  void remember(String key, String? value) =>
      value == null ? memory.remove(key) : memory[key] = value;

  @override
  List<CommandInfo> get allCommands => commands;

  @override
  List<CommandInfo> commands = const [
    CommandInfo(name: 'new', description: 'Start over'),
    CommandInfo(name: 'daily-brief', description: 'The day in short'),
    CommandInfo(
      name: 'tools',
      description: 'Only in the app',
      surfaces: {Surface.app},
    ),
  ];
}

ChannelSetup setupFor(
  String token, {
  JsonMap settings = const {},
  Clock clock = const SystemClock(),
}) => ChannelSetup(
  settings: settings,
  secrets: {'token': token},
  http: ServiceClient(client: HttpClient()..findProxy = (_) => 'DIRECT'),
  clock: clock,
);

TelegramAdapter adapterFor(
  FakeTelegram server, {
  JsonMap settings = const {},
  Clock clock = const SystemClock(),
}) =>
    TelegramChannel(baseUrl: server.url)
        .open(setupFor(token, settings: settings, clock: clock));

/// Waits, without sleeping long, until [done] holds.
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  if (!done()) throw StateError('It did not happen');
}

// Builders of updates.

JsonMap user(int id, {String? name, String? username, bool isBot = false}) =>
    withoutNulls({
      'id': id,
      'is_bot': isBot,
      'first_name': name ?? 'User$id',
      'username': username,
    });

JsonMap privateChat(int id) => {
  'id': id,
  'type': 'private',
  'first_name': 'User$id',
};

JsonMap groupChat(int id, {bool isForum = false}) => withoutNulls({
  'id': id,
  'type': 'supergroup',
  'title': 'Team',
  'is_forum': isForum ? true : null,
});

/// An update with a message; [extra] are further fields of the message.
JsonMap message(
  int updateId, {
  String? text,
  int chatId = 7,
  JsonMap? chat,
  JsonMap? from,
  int? messageId,
  JsonMap extra = const {},
}) => {
  'update_id': updateId,
  'message': {
    'message_id': messageId ?? updateId,
    'date': 1800000000,
    'chat': chat ?? privateChat(chatId),
    'from': from ?? user(chatId),
    'text': ?text,
    ...extra,
  },
};

JsonMap entity(
  String type,
  int offset,
  int length, [
  JsonMap extra = const {},
]) => {'type': type, 'offset': offset, 'length': length, ...extra};
