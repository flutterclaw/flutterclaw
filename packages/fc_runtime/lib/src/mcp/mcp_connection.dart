import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../tools/net/safe_http.dart';
import '../tools/net/shown_address.dart';
import 'mcp_client.dart';
import 'mcp_event_stream.dart';
import 'mcp_protocol.dart';
import 'mcp_refusal.dart';
import 'mcp_resources.dart';
import 'sign_in/mcp_challenge.dart';

final Logger _log = Logger('fc.mcp');

/// Talks to one server over Streamable HTTP, or over the event stream of older
/// servers.
///
/// The first request finds out what the server speaks: 2026-07-28, which has no
/// sessions, or one of the versions before it, which begin with a handshake.
/// Nothing is kept open between requests, so an idle connection costs nothing.
final class McpConnection implements McpClient {
  McpConnection({
    required this.url,
    required this._http,
    required this._credentials,
    required this._appVersion,
    required this._onToolsChanged,
    this._address,
    this._renew,
    this._pause = _waited,
    Reach? reach,
  }) : _reach = reach ?? ConfiguredReach(url);

  static const int _maxBytes = 20 * 1024 * 1024;

  /// How often in a row asking for the rest of a stream may fail.
  static const int _maxFailures = 5;
  static const Duration _shortestPause = Duration(seconds: 1);
  static const Duration _longestPause = Duration(minutes: 1);
  static const Duration quickTimeout = McpClient.quickTimeout;
  final Uri url;
  final SafeHttp _http;

  /// Gives [url] with what of it nobody else may see. Null when that is nothing.
  final Future<Uri> Function()? _address;

  /// The headers with the secrets of the owner. Read for every request, so a new
  /// one works at once.
  final Future<Map<String, String>> Function() _credentials;

  /// Told when the server did not accept those. Returns whether there are others
  /// by now.
  final Future<bool> Function(Map<String, String> refused)? _renew;
  final String _appVersion;
  final void Function() _onToolsChanged;

  /// Waits before the rest of a stream is asked for.
  final Future<void> Function(Duration pause, CancelToken cancel) _pause;
  final Mutex _opening = Mutex();

  McpEra? _era;
  int _nextId = 1;

  /// Side messages that are on their way.
  int _asides = 0;
  static const int _maxAsides = 8;

  final Reach _reach;

  /// What was sent last to prove who asks.
  List<String> _shownKeys = const [];

  Future<Uri> _whole() async => await _address?.call() ?? url;

  late final McpEventStream _stream = McpEventStream(
    url: url,
    http: _sendRaw,
    clientInfo: _clientInfo,
    onToolsChanged: _onToolsChanged,
  );

  late final JsonMap _clientInfo = clientInfoOf(_appVersion);

  /// Agrees on a protocol version if that has not happened yet.
  Future<McpEra> open(CancelToken cancel) async {
    final known = _era;
    if (known != null) return known;
    return _opening.run(() async => _era ??= await _negotiate(cancel));
  }

  @override
  bool get hasResources =>
      _era is StreamEra ? _stream.hasResources : _era?.hasResources ?? false;

  @override
  Future<JsonMap> request(
    String method,
    JsonMap params, {
    required CancelToken cancel,
    Map<String, String> headers = const {},
    Duration timeout = McpClient.quickTimeout,
    void Function(JsonMap progress)? onProgress,
  }) async {
    try {
      return await _request(
        method,
        params,
        cancel: cancel,
        headers: headers,
        timeout: timeout,
        onProgress: onProgress,
      );
    } on McpException catch (error) {
      // Servers like to repeat what they were asked for.
      final whole = await _whole();
      throw error.without([
        ...?behindStars(url, '$whole'),
        ...?behindStars(shownAddress(whole), '$whole'),
        ..._shownKeys,
      ]);
    }
  }

  /// A session that has expired is replaced once; the server has not handled the
  /// request then.
  Future<JsonMap> _request(
    String method,
    JsonMap params, {
    required CancelToken cancel,
    required Map<String, String> headers,
    required Duration timeout,
    required void Function(JsonMap progress)? onProgress,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final McpEra era;
      try {
        era = await open(cancel);
      } on McpException catch (error) {
        // Whatever the handshake did, the request never left the phone.
        throw error.forRequest(wasSent: false);
      }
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
  @override
  Future<void> close() async {
    final era = _era;
    _era = null;
    if (era is! HandshakeEra || era.sessionId == null) return;
    final cancel = CancelToken();
    try {
      final response = await _http.send(
        'DELETE',
        await _whole(),
        cancel: cancel,
        headers: _headersOf(era),
        credentials: await _credentials(),
        reach: _reach,
        timeout: const Duration(seconds: 3),
      );
      response.discard();
    } on Exception catch (error) {
      _log.fine('Ending a session failed: ${error.runtimeType}');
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
        if (mutual != null) {
          return ModernEra(
            mutual,
            hasResources: offersResources(found.object('capabilities')),
          );
        }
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
        // without a session, and some break over it. An outage, which often
        // comes from a machine in front of the server, says nothing about the
        // version, and asking again at once would only add to it.
        final status = error.status;
        if (status == null || status > 501 || status == 429) rethrow;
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
      throw unknownVersion(version);
    }
    final era = HandshakeEra(
      version,
      sessionId: sessionId,
      hasResources: offersResources(result.object('capabilities')),
    );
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

  Future<SafeHttpResponse> _sendRaw(
    String method,
    Uri to, {
    required CancelToken cancel,
    JsonMap? message,
  }) => _withLogin(
    (credentials) async => _http.send(
      method,
      to == url ? await _whole() : to,
      cancel: cancel,
      headers: {
        if (message == null)
          'Accept': 'text/event-stream'
        else
          'Content-Type': 'application/json',
      },
      credentials: credentials,
      body: message == null ? null : utf8.encode(jsonEncode(message)),
      reach: _reach,
      followRedirects: message == null,
      timeout: quickTimeout,
    ),
  );

  /// Sends again with a new login when the server does not take the one there
  /// is. It has done nothing then.
  Future<SafeHttpResponse> _withLogin(
    Future<SafeHttpResponse> Function(Map<String, String> credentials) send,
  ) async {
    final credentials = await _credentials();
    _shownKeys = [
      for (final value in credentials.values)
        // Something short is a word rather than a key.
        if (value.split(' ').last case final key when key.length >= 8) key,
    ];
    final response = await send(credentials);
    if (response.status != 401 || !(await _renew?.call(credentials) ?? false)) {
      return response;
    }
    response.discard();
    return send(await _credentials());
  }

  Future<SafeHttpResponse> _post(
    JsonMap message, {
    required Map<String, String> headers,
    required CancelToken cancel,
    required Duration timeout,
  }) async {
    try {
      return await _withLogin(
        (credentials) async => _http.send(
          'POST',
          await _whole(),
          cancel: cancel,
          headers: {'Content-Type': 'application/json', ...headers},
          credentials: credentials,
          body: utf8.encode(jsonEncode(message)),
          reach: _reach,
          timeout: timeout,
        ),
      );
    } on SafeHttpException catch (error) {
      throw brokenBy(error);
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
            '_meta': ?requestMeta(
              era,
              _clientInfo,
              progressToken: onProgress == null ? null : id,
            ),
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
      return resultOfAnswer(message, status: response.status);
    } on SafeHttpException catch (error) {
      // From reading the answer, or from asking for the rest of it.
      throw brokenBy(error, wasSent: true);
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
    if (loginWantedBy(response) ?? await _loginMeantBy(response)
        case final login?) {
      response.discard();
      throw login;
    }
    if (status == 404 && era is HandshakeEra && era.sessionId != null) {
      response.discard();
      throw const McpSessionExpired();
    }
    final (:bytes, :wasCut) = await response.read(
      maxBytes: _maxBytes,
      timeout: quickTimeout,
    );
    if (wasCut) throw const McpTransportError('The answer is too large.');
    final body = utf8.decode(bytes, allowMalformed: true);
    final mimeType = response.mimeType;
    if (status >= 400 &&
        status < 500 &&
        era is HandshakeEra &&
        endsSession(body, mimeType: mimeType, era: era)) {
      throw const McpSessionExpired();
    }
    for (final message in mcpMessagesIn(body)) {
      if (_isAnswer(message, id)) return message;
      _handle(message, era: era, onProgress: onProgress);
    }
    if (!response.isOk) {
      throw refusedWith(status, reasonIn(body, mimeType: mimeType));
    }
    throw McpTransportError(
      'The server did not answer in the way MCP servers do.',
      status: status,
    );
  }

  /// Errors about the request as a whole may come without its id. Whatever is
  /// in front of a server has errors too, in forms of its own.
  static bool _isAnswer(JsonMap message, int id) {
    final isError = message.object('error') != null;
    return message['id'] == id
        ? isError || message.containsKey('result')
        : message['id'] == null && isError && message.containsKey('jsonrpc');
  }

  /// A 403 is often a server that wants a login without saying so. With a key
  /// it rather means that the key may not do this.
  Future<McpLoginRequired?> _loginMeantBy(SafeHttpResponse response) async =>
      response.status == 403 &&
          (response.header('www-authenticate') != null ||
              response.mimeType != 'application/json' &&
                  _shownKeys.isEmpty &&
                  await _whole() == url)
      ? const McpLoginRequired()
      : null;

  Future<JsonMap> _fromStream(
    int id,
    SafeHttpResponse first, {
    required McpEra? era,
    required CancelToken cancel,
    required void Function(JsonMap progress)? onProgress,
  }) async {
    var response = first;
    String? lastEventId;
    var pause = _shortestPause;
    while (true) {
      try {
        var size = 0;
        final body = response.body.map((chunk) {
          size += chunk.length;
          if (size > _maxBytes) {
            throw const McpTransportError('The answer is too large.');
          }
          return chunk;
        });
        final events = decodeSse(body, onRetry: (wanted) => pause = wanted);
        await for (final event in events) {
          lastEventId = event.id ?? lastEventId;
          for (final message in mcpMessagesIn(event.data)) {
            if (message['id'] == id && !message.containsKey('method')) {
              return message;
            }
            _handle(message, era: era, onProgress: onProgress);
          }
        }
      } on SafeHttpException catch (error) {
        if (lastEventId == null) throw brokenBy(error, wasSent: true);
      }
      // A server may close the stream while it still works. With an event id it
      // can be asked for the rest, and the request must not be sent again.
      if (lastEventId == null || era is! HandshakeEra) {
        throw McpTransportError(
          'The server ended the connection without an answer.',
          status: first.status,
        );
      }
      // As often as the server closes it. The time limit of the request ends
      // that.
      response = await _rest(era, lastEventId, pause: pause, cancel: cancel);
    }
  }

  /// Opens the stream again after [lastEventId]. The phone may just be between
  /// two networks, so a failure is not the end.
  Future<SafeHttpResponse> _rest(
    HandshakeEra era,
    String lastEventId, {
    required Duration pause,
    required CancelToken cancel,
  }) async {
    var wait = pause < _shortestPause ? _shortestPause : pause;
    for (var failures = 1; ; failures++) {
      await _pause(wait < _longestPause ? wait : _longestPause, cancel);
      wait *= 2;
      final isLast = failures >= _maxFailures;
      try {
        final credentials = await _credentials();
        final response = await _http.send(
          'GET',
          await _whole(),
          cancel: cancel,
          headers: {
            ..._headersOf(era),
            'Accept': 'text/event-stream',
            'Last-Event-ID': lastEventId,
          },
          credentials: credentials,
          reach: _reach,
        );
        final status = response.status;
        if (response.isOk && response.mimeType == 'text/event-stream') {
          return response;
        }
        response.discard();
        if (isLast || status != 429 && status < 500) break;
      } on SafeHttpException {
        if (isLast) rethrow;
      } on McpException catch (error) {
        // A sign-in that is renewed now needs the network too. The server has
        // the request all the same.
        if (isLast) throw error.forRequest(wasSent: true);
      }
    }
    throw const McpTransportError(
      'The server ended the connection without an answer.',
    );
  }

  static Future<void> _waited(Duration pause, CancelToken cancel) =>
      cancel.delay(pause);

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
