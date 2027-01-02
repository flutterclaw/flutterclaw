import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../tools/net/safe_http.dart';
import '../tools/pipeline/json_limits.dart';
import 'mcp_protocol.dart';
import 'mcp_refusal.dart';
import 'mcp_resources.dart';
import 'sign_in/mcp_challenge.dart';

/// Sends a request to the server of a connection, with its token.
typedef McpHttp = Future<SafeHttpResponse> Function(
  String method,
  Uri url, {
  required CancelToken cancel,
  JsonMap? message,
});

/// The transport of servers from before Streamable HTTP (2024-11-05): all they
/// say comes on one event stream, whose first event names where to send to.
///
/// The stream is the session. It is opened for one request and closed after it,
/// so that nothing stays open in between, at the price of a handshake each time.
final class McpEventStream {
  McpEventStream({
    required this.url,
    required this._http,
    required this._clientInfo,
    required this._onToolsChanged,
  });

  static const int _maxBytes = 20 * 1024 * 1024;

  /// Pings of one exchange that are answered.
  static const int _maxAnswers = 8;

  final Uri url;
  final McpHttp _http;
  final JsonMap _clientInfo;
  final void Function() _onToolsChanged;

  /// What the server said about that in the last handshake.
  bool hasResources = false;

  /// Whether the server has such a stream at its address.
  Future<bool> isOffered(CancelToken cancel, Duration timeout) async {
    try {
      return await _within(cancel, timeout, (deadline) async {
        final stream = await _open(deadline);
        await stream.events.cancel();
        return true;
      });
    } on McpTransportError {
      return false;
    }
  }

  /// Sends [method] and waits for its result.
  Future<JsonMap> request(
    String method,
    JsonMap params, {
    required CancelToken cancel,
    required Duration timeout,
    void Function(JsonMap progress)? onProgress,
  }) async {
    var isAsked = false;
    try {
      return await _within(
        cancel,
        timeout,
        (deadline) => _exchange(
          method,
          params,
          deadline,
          onAsk: () => isAsked = true,
          onProgress: onProgress,
        ),
      );
    } on McpException catch (error) {
      if (isAsked) rethrow;
      // Whatever the handshake did, the request never left the phone.
      throw error.forRequest(wasSent: false);
    }
  }

  Future<JsonMap> _exchange(
    String method,
    JsonMap params,
    CancelToken deadline, {
    required void Function() onAsk,
    required void Function(JsonMap progress)? onProgress,
  }) async {
    final stream = await _open(deadline);
    try {
      final hello = await _ask(stream, 1, 'initialize', {
        'protocolVersion': const StreamEra().version,
        'capabilities': const <String, Object?>{},
        'clientInfo': _clientInfo,
      }, deadline);
      final about = _resultOf(hello);
      hasResources = offersResources(about.object('capabilities'));
      await _post(stream, {
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      }, deadline);
      onAsk();
      final answer = await _ask(
        stream,
        2,
        method,
        {
          ...params,
          if (onProgress != null) '_meta': {'progressToken': 2},
        },
        deadline,
        onProgress: onProgress,
      );
      return _resultOf(answer);
    } finally {
      await stream.events.cancel();
    }
  }

  Future<T> _within<T>(
    CancelToken cancel,
    Duration timeout,
    Future<T> Function(CancelToken deadline) exchange,
  ) async {
    final deadline = cancel.child();
    final timer = Timer(timeout, () => deadline.cancel('timeout'));
    try {
      return await exchange(deadline);
    } on SafeHttpException catch (error) {
      throw brokenBy(error);
    } on CancelledException {
      cancel.throwIfCancelled();
      throw McpTransportError(
        'The server did not answer within ${timeout.inSeconds} seconds.',
      );
    } finally {
      timer.cancel();
      deadline.dispose();
    }
  }

  Future<({Uri endpoint, StreamIterator<SseEvent> events})> _open(
    CancelToken cancel,
  ) async {
    final response = await _http('GET', url, cancel: cancel);
    if (loginWantedBy(response) case final login?) {
      response.discard();
      throw login;
    }
    if (!response.isOk || response.mimeType != 'text/event-stream') {
      response.discard();
      throw McpTransportError(
        'The server did not answer in the way MCP servers do.',
        status: response.status,
        wasExecuted: false,
      );
    }
    var size = 0;
    final events = StreamIterator(
      decodeSse(
        response.body.map((chunk) {
          size += chunk.length;
          if (size > _maxBytes) {
            throw const McpTransportError('The answer is too large.');
          }
          return chunk;
        }),
      ),
    );
    var isOpen = false;
    try {
      while (await events.moveNext()) {
        if (events.current.event != 'endpoint') continue;
        final endpoint = response.url.resolve(events.current.data.trim());
        // The token goes where the messages go: nowhere else than the server
        // the user has named.
        if (endpoint.scheme != url.scheme ||
            endpoint.host != url.host ||
            endpoint.port != url.port) {
          throw const McpTransportError(
            'The server wants its messages at another address. They were not '
            'sent there.',
            wasExecuted: false,
          );
        }
        isOpen = true;
        return (endpoint: endpoint, events: events);
      }
      throw const McpTransportError(
        'The server did not say where to send messages.',
        wasExecuted: false,
      );
    } on FormatException {
      throw const McpTransportError(
        'The server named a broken address.',
        wasExecuted: false,
      );
    } finally {
      if (!isOpen) await events.cancel();
    }
  }

  Future<void> _post(
    ({Uri endpoint, StreamIterator<SseEvent> events}) stream,
    JsonMap message,
    CancelToken cancel,
  ) async {
    final response = await _http(
      'POST',
      stream.endpoint,
      cancel: cancel,
      message: message,
    );
    if (!response.isOk) throw await refusalOf(response);
    response.discard();
  }

  /// Sends what the server wants to know while it works on a request. A failure
  /// of that says nothing about the request, which it has.
  Future<void> _reply(
    ({Uri endpoint, StreamIterator<SseEvent> events}) stream,
    JsonMap message,
    CancelToken cancel,
  ) async {
    try {
      await _post(stream, message, cancel);
    } on SafeHttpException catch (error) {
      throw brokenBy(error, wasSent: true);
    } on McpException catch (error) {
      throw error.forRequest(wasSent: true);
    }
  }

  /// Sends a request and reads the stream up to its answer.
  Future<JsonMap> _ask(
    ({Uri endpoint, StreamIterator<SseEvent> events}) stream,
    int id,
    String method,
    JsonMap params,
    CancelToken cancel, {
    void Function(JsonMap progress)? onProgress,
  }) async {
    await _post(stream, {
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    }, cancel);
    var answered = 0;
    while (await stream.events.moveNext()) {
      for (final message in mcpMessagesIn(stream.events.current.data)) {
        final name = message.str('method');
        if (name == null) {
          if (message['id'] == id) return message;
        } else if (message['id'] case final asked?) {
          if (answered++ >= _maxAnswers) continue;
          await _reply(stream, answerToServer(asked, name), cancel);
        } else if (name == 'notifications/tools/list_changed') {
          _onToolsChanged();
        } else if (name == 'notifications/progress') {
          onProgress?.call(message.object('params') ?? const {});
        }
      }
    }
    throw const McpTransportError(
      'The server ended the connection without an answer.',
    );
  }

  static JsonMap _resultOf(JsonMap message) {
    if (message.object('error') case final error?) {
      throw McpServerError(
        error.integer('code') ?? 0,
        error.str('message') ?? 'unknown error',
        data: error.object('data') ?? const {},
      );
    }
    final result = message.object('result');
    if (result != null) return result;
    throw const McpTransportError('The server sent an invalid answer.');
  }
}

/// The messages in a body or in the data of one event.
List<JsonMap> mcpMessagesIn(String text) {
  if (text.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(text);
    // Nothing a server says for a good reason is nested like that.
    if (jsonProblem(decoded) != null) return const [];
    return switch (decoded) {
      final List<Object?> batch => [for (final item in batch) ?asJsonMap(item)],
      _ => [?asJsonMap(decoded)],
    };
  } on FormatException {
    return const [];
  }
}

/// This client offers nothing a server could ask for except a sign of life.
JsonMap answerToServer(Object requestId, String method) => {
  'jsonrpc': '2.0',
  'id': requestId,
  if (method == 'ping')
    'result': const <String, Object?>{}
  else
    'error': {'code': -32601, 'message': 'Method not found'},
};
