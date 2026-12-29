import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../tools/net/safe_http.dart';
import 'mcp_event_stream.dart';
import 'mcp_protocol.dart';

final Logger _log = Logger('fc.mcp');

/// Talks to one server over Streamable HTTP, or over the event stream of older
/// servers.
///
/// The first request finds out what the server speaks: 2026-07-28, which has no
/// sessions, or one of the versions before it, which begin with a handshake.
/// Nothing is kept open between requests, so an idle connection costs nothing.
final class McpConnection {
  McpConnection({
    required this.url,
    required this._http,
    required this._credential,
    this._ownHeaders = _none,
    required this._appVersion,
    required this._onToolsChanged,
    this.resumeDelay = const Duration(seconds: 1),
    Reach? reach,
  }) : _reach = reach ?? ConfiguredReach(url);

  static const int _maxBytes = 20 * 1024 * 1024;
  static const int _maxResumes = 5;
  static const Duration quickTimeout = Duration(seconds: 20);

  final Uri url;
  final SafeHttp _http;

  /// The bearer token, or null. Read for every request, so a new one works at
  /// once.
  final Future<String?> Function() _credential;

  /// Headers of the user, which are as secret as the token.
  final Future<Map<String, String>> Function() _ownHeaders;

  static Future<Map<String, String>> _none() async => const {};

  final String _appVersion;
  final void Function() _onToolsChanged;

  /// Pause before a broken stream is resumed.
  final Duration resumeDelay;
  final Mutex _opening = Mutex();

  McpEra? _era;
  int _nextId = 1;

  /// Side messages that are on their way.
  int _asides = 0;
  static const int _maxAsides = 8;

  final Reach _reach;

  late final McpEventStream _stream = McpEventStream(
    url: url,
    http: _sendRaw,
    clientInfo: _clientInfo,
    onToolsChanged: _onToolsChanged,
  );

  JsonMap get _clientInfo => {'name': 'FlutterClaw', 'version': _appVersion};

  /// Agrees on a protocol version if that has not happened yet.
  Future<McpEra> open(CancelToken cancel) async {
    final known = _era;
    if (known != null) return known;
    return _opening.run(() async => _era ??= await _negotiate(cancel));
  }

  /// Sends a request and returns its result. A session that has expired is
  /// replaced once; the server has not handled the request then.
  ///
  /// [headers] are added for servers of the modern era.
  Future<JsonMap> request(
    String method,
    JsonMap params, {
    required CancelToken cancel,
    Map<String, String> headers = const {},
    Duration timeout = quickTimeout,
    void Function(JsonMap progress)? onProgress,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final era = await open(cancel);
      try {
        if (era is StreamEra) {
          return await _stream.request(
            method,
            params,
            cancel: cancel,
            timeout: timeout,
            onProgress: onProgress,
          );
        }
        return await _send(
          method,
          params,
          era: era,
          headers: headers,
          cancel: cancel,
          timeout: timeout,
          onProgress: onProgress,
        );
      } on McpSessionExpired {
        if (identical(_era, era)) _era = null;
        if (attempt > 0) {
          throw const McpTransportError(
            'The server keeps ending the session.',
            wasExecuted: false,
          );
        }
      } on McpServerError catch (error) {
        // The server was updated since.
        if (error.code != unsupportedVersionCode || attempt > 0) rethrow;
        if (identical(_era, era)) _era = null;
      }
    }
  }

  /// Ends the session. Failures do not matter: the server ends it by itself.
  Future<void> close() async {
    final era = _era;
    _era = null;
    if (era is! HandshakeEra || era.sessionId == null) return;
    final cancel = CancelToken();
    try {
      final response = await _http.send(
        'DELETE',
        url,
        cancel: cancel,
        headers: _headersOf(era),
        credentials: await _credentials(),
        reach: _reach,
        timeout: const Duration(seconds: 3),
      );
      response.discard();
    } on Exception catch (error) {
      _log.fine('Ending a session failed: $error');
    } finally {
      cancel.dispose();
    }
  }

  Future<McpEra> _negotiate(CancelToken cancel) async {
    var version = modernVersions.first;
    for (var attempt = 0; attempt < 2; attempt++) {
      final List<String> supported;
      try {
        final found = await _send(
          'server/discover',
          const {},
          era: ModernEra(version),
          cancel: cancel,
          timeout: quickTimeout,
        );
        supported = found.strings('supportedVersions');
        final mutual = modernVersions.where(supported.contains).firstOrNull;
        if (mutual != null) return ModernEra(mutual);
        return await _older(cancel);
      } on McpServerError catch (error) {
        if (error.code != unsupportedVersionCode) return _older(cancel);
        final mutual = modernVersions
            .where(error.supportedVersions.contains)
            .firstOrNull;
        if (mutual != null && attempt == 0) {
          version = mutual;
          continue;
        }
        if (error.supportedVersions.isEmpty ||
            error.supportedVersions.any(handshakeVersions.contains)) {
          return _older(cancel);
        }
        throw const McpTransportError(
          'The server speaks a newer version of the protocol than this app.',
          wasExecuted: false,
        );
      } on McpTransportError catch (error) {
        // An older server rejects a method it does not know, or a request
        // without a session. An outage says nothing about the version.
        final status = error.status;
        if (status == null || status >= 500 || status == 429) rethrow;
        return _older(cancel);
      } on McpSessionExpired {
        return _older(cancel);
      }
    }
    throw StateError('unreachable');
  }

  Future<McpEra> _older(CancelToken cancel) async {
    try {
      return await _handshake(cancel);
    } on McpTransportError catch (error) {
      // A server from before Streamable HTTP takes nothing at its address.
      if (!const {400, 404, 405}.contains(error.status) ||
          !await _stream.isOffered(cancel, quickTimeout)) {
        rethrow;
      }
      return const StreamEra();
    }
  }

  Future<McpEra> _handshake(CancelToken cancel) async {
    String? sessionId;
    final result = await _send(
      'initialize',
      {
        'protocolVersion': handshakeVersions.first,
        'capabilities': const <String, Object?>{},
        'clientInfo': _clientInfo,
      },
      era: null,
      cancel: cancel,
      timeout: quickTimeout,
      onHeaders: (response) => sessionId = response.header('mcp-session-id'),
    );
    final version = result.str('protocolVersion') ?? '';
    if (!handshakeVersions.contains(version)) {
      // Only a version is repeated: the model takes this sentence for ours.
      final name = RegExp(r'^[0-9.-]{1,20}$').hasMatch(version)
          ? 'version $version of the protocol'
          : 'a version of the protocol';
      throw McpTransportError(
        'The server speaks $name that this app does not know.',
        wasExecuted: false,
      );
    }
    final era = HandshakeEra(version, sessionId: sessionId);
    final response = await _post(
      const {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      headers: _headersOf(era),
      cancel: cancel,
      timeout: quickTimeout,
    );
    response.discard();
    return era;
  }

  Map<String, String> _headersOf(McpEra? era, [String? method]) => {
    'Accept': 'application/json, text/event-stream',
    if (era != null) 'MCP-Protocol-Version': era.version,
    if (era case HandshakeEra(:final sessionId?)) 'Mcp-Session-Id': sessionId,
    if (era is ModernEra) 'Mcp-Method': ?method,
  };

  Future<Map<String, String>> _credentials() async {
    final token = await _credential();
    return {
      ...await _ownHeaders(),
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<SafeHttpResponse> _sendRaw(
    String method,
    Uri to, {
    required CancelToken cancel,
    JsonMap? message,
  }) async => _http.send(
    method,
    to,
    cancel: cancel,
    headers: {
      if (message == null)
        'Accept': 'text/event-stream'
      else
        'Content-Type': 'application/json',
    },
    credentials: await _credentials(),
    body: message == null ? null : utf8.encode(jsonEncode(message)),
    reach: _reach,
    followRedirects: message == null,
    timeout: quickTimeout,
  );

  Future<SafeHttpResponse> _post(
    JsonMap message, {
    required Map<String, String> headers,
    required CancelToken cancel,
    required Duration timeout,
  }) async {
    try {
      return await _http.send(
        'POST',
        url,
        cancel: cancel,
        headers: {'Content-Type': 'application/json', ...headers},
        credentials: await _credentials(),
        body: utf8.encode(jsonEncode(message)),
        reach: _reach,
        timeout: timeout,
      );
    } on SafeHttpException catch (error) {
      throw McpTransportError(error.message, wasExecuted: error.wasSent);
    }
  }

  /// Sends one request and waits for its response. [era] is null for the
  /// handshake itself.
  Future<JsonMap> _send(
    String method,
    JsonMap params, {
    required McpEra? era,
    required CancelToken cancel,
    required Duration timeout,
    Map<String, String> headers = const {},
    void Function(SafeHttpResponse response)? onHeaders,
    void Function(JsonMap progress)? onProgress,
  }) async {
    final id = _nextId++;
    final deadline = cancel.child();
    final timer = Timer(timeout, () => deadline.cancel('timeout'));
    try {
      final response = await _post(
        {
          'jsonrpc': '2.0',
          'id': id,
          'method': method,
          'params': {
            ...params,
            if (era is ModernEra || onProgress != null)
              '_meta': {
                if (era is ModernEra) ...{
                  'io.modelcontextprotocol/protocolVersion': era.version,
                  'io.modelcontextprotocol/clientInfo': _clientInfo,
                  'io.modelcontextprotocol/clientCapabilities':
                      const <String, Object?>{},
                },
                if (onProgress != null) 'progressToken': id,
              },
          },
        },
        headers: {..._headersOf(era, method), if (era is ModernEra) ...headers},
        cancel: deadline,
        timeout: timeout,
      );
      onHeaders?.call(response);
      final message = await _responseTo(
        id,
        response,
        era: era,
        cancel: deadline,
        onProgress: onProgress,
      );
      return _resultOf(message);
    } on SafeHttpException catch (error) {
      throw McpTransportError(error.message);
    } on CancelledException {
      if (era is HandshakeEra) _tellCancelled(id, era);
      cancel.throwIfCancelled();
      throw McpTransportError(
        'The server did not answer within ${timeout.inSeconds} seconds.',
      );
    } finally {
      timer.cancel();
      deadline.dispose();
    }
  }

  static JsonMap _resultOf(JsonMap message) {
    final error = message.object('error');
    if (error != null) {
      throw McpServerError(
        error.integer('code') ?? 0,
        error.str('message') ?? 'unknown error',
        data: error.object('data') ?? const {},
      );
    }
    final result = message.object('result');
    if (result == null) {
      throw const McpTransportError('The server sent an invalid answer.');
    }
    if (result.str('resultType') == 'input_required') {
      throw const McpTransportError(
        'The server asks for more input in a way this app does not support.',
        wasExecuted: false,
      );
    }
    return result;
  }

  /// Reads the answer to request [id], which comes as JSON or as the end of an
  /// event stream.
  Future<JsonMap> _responseTo(
    int id,
    SafeHttpResponse response, {
    required McpEra? era,
    required CancelToken cancel,
    required void Function(JsonMap progress)? onProgress,
  }) async {
    if (response.mimeType == 'text/event-stream' && response.isOk) {
      return _fromStream(
        id,
        response,
        era: era,
        cancel: cancel,
        onProgress: onProgress,
      );
    }
    final status = response.status;
    if (status == 401 || status == 403 && response.mimeType != _json) {
      response.discard();
      throw const McpLoginRequired();
    }
    final hasSession = era is HandshakeEra && era.sessionId != null;
    if (status == 404 && hasSession) {
      response.discard();
      throw const McpSessionExpired();
    }
    final (:bytes, :wasCut) = await response.read(
      maxBytes: _maxBytes,
      timeout: quickTimeout,
    );
    if (wasCut) throw const McpTransportError('The answer is too large.');
    for (final message in mcpMessagesIn(
      utf8.decode(bytes, allowMalformed: true),
    )) {
      // Errors about the request as a whole may come without its id.
      if (message['id'] == id ||
          (message['id'] == null && message.containsKey('error'))) {
        return message;
      }
      _handle(message, era: era, onProgress: onProgress);
    }
    throw McpTransportError(
      response.isOk
          ? 'The server did not answer in the way MCP servers do.'
          : 'The server answered with an error ($status).',
      status: status,
      wasExecuted: response.isOk || status >= 500,
    );
  }

  static const String _json = 'application/json';

  Future<JsonMap> _fromStream(
    int id,
    SafeHttpResponse first, {
    required McpEra? era,
    required CancelToken cancel,
    required void Function(JsonMap progress)? onProgress,
  }) async {
    var response = first;
    String? lastEventId;
    for (var resumes = 0; ; resumes++) {
      try {
        var size = 0;
        final body = response.body.map((chunk) {
          size += chunk.length;
          if (size > _maxBytes) {
            throw const McpTransportError('The answer is too large.');
          }
          return chunk;
        });
        await for (final event in decodeSse(body)) {
          lastEventId = event.id ?? lastEventId;
          for (final message in mcpMessagesIn(event.data)) {
            if (message['id'] == id && !message.containsKey('method')) {
              return message;
            }
            _handle(message, era: era, onProgress: onProgress);
          }
        }
      } on SafeHttpException catch (error) {
        if (lastEventId == null) throw McpTransportError(error.message);
      }
      // A server may close the stream while it still works. With an event id it
      // can be asked for the rest, and the request must not be sent again.
      if (lastEventId == null ||
          era is! HandshakeEra ||
          resumes >= _maxResumes) {
        throw const McpTransportError(
          'The server ended the connection without an answer.',
        );
      }
      await cancel.delay(resumeDelay);
      response = await _http.send(
        'GET',
        url,
        cancel: cancel,
        headers: {
          ..._headersOf(era),
          'Accept': 'text/event-stream',
          'Last-Event-ID': lastEventId,
        },
        credentials: await _credentials(),
        reach: _reach,
      );
      if (!response.isOk || response.mimeType != 'text/event-stream') {
        response.discard();
        throw const McpTransportError(
          'The server ended the connection without an answer.',
        );
      }
    }
  }

  /// What the server sends besides the answer.
  void _handle(
    JsonMap message, {
    required McpEra? era,
    required void Function(JsonMap progress)? onProgress,
  }) {
    final method = message.str('method');
    if (method == null) return;
    if (message['id'] case final requestId?) {
      if (era is HandshakeEra) _answer(requestId, method, era);
      return;
    }
    switch (method) {
      case 'notifications/tools/list_changed':
        _onToolsChanged();
      case 'notifications/progress':
        onProgress?.call(message.object('params') ?? const {});
    }
  }

  void _answer(Object requestId, String method, HandshakeEra era) =>
      _sendAside(answerToServer(requestId, method), era);

  void _tellCancelled(int id, HandshakeEra era) => _sendAside({
    'jsonrpc': '2.0',
    'method': 'notifications/cancelled',
    'params': {'requestId': id},
  }, era);

  /// Sends a message nobody waits for.
  ///
  /// Every request of a server costs one, so a server that floods the client
  /// gets no more answers than fit on the way at a time.
  void _sendAside(JsonMap message, HandshakeEra era) {
    if (_asides >= _maxAsides) return;
    _asides++;
    final cancel = CancelToken();
    unawaited(
      _post(
            message,
            headers: _headersOf(era),
            cancel: cancel,
            timeout: const Duration(seconds: 5),
          )
          .then<void>(
            (response) => response.discard(),
            onError: (Object error) => _log.fine('Side message lost: $error'),
          )
          .whenComplete(() {
            _asides--;
            cancel.dispose();
          }),
    );
  }
}
