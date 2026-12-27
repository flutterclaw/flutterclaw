import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../api/api_call.dart';
import '../api/api_error.dart';
import '../api/api_routes.dart';
import '../api/api_streams.dart';
import '../context.dart';
import 'mcp_messages.dart';
import 'mcp_tools.dart';

final Logger _log = Logger('fc.gateway.mcp');

/// The phone as an MCP server, over Streamable HTTP.
///
/// It keeps no sessions: each POST is answered by itself. Versions from
/// [modernVersions] name themselves on every request; older clients begin with
/// `initialize`.
final class McpEndpoint {
  McpEndpoint(this._context, this._streams, {this.maxConcurrentCalls = 4});

  final GatewayContext _context;
  final ApiStreams _streams;
  final int maxConcurrentCalls;

  /// Calls that run now, by caller and request id, so they can be cancelled.
  final Map<String, CancelToken> _calls = {};
  final CancelToken _life = CancelToken();

  ClawRuntime get _runtime => _context.runtime;

  void register(ApiRoutes routes) => routes.post('/mcp', _post);

  /// Ends the calls that still run.
  void close() => _life.cancel('The gateway stopped.');

  Future<HttpReply> _post(ApiCall call) async {
    Object? id;
    try {
      final message = await _message(call);
      id = message['id'];
      final method = message.str('method');
      final isNotification = !message.containsKey('id');
      if (method == null || isNotification) {
        if (method == 'notifications/cancelled') _cancel(call, message);
        return HttpReply.text('', status: 202);
      }
      if (id is! String && id is! num) {
        throw const McpRefusal(
          invalidRequest,
          'The id of a request is a string or a number',
          status: 400,
        );
      }
      final params = message.object('params') ?? const <String, Object?>{};
      final isModern = _isModern(call, method, params);
      if (method == 'tools/call') {
        return await _callTool(call, id!, params, isModern: isModern);
      }
      final result = _result(call, method, params, isModern: isModern);
      return HttpReply.json(resultMessage(id, _complete(result, isModern)));
    } on McpRefusal catch (refusal) {
      return HttpReply.json(
        errorMessage(id, refusal.code, refusal.message, data: refusal.data),
        status: refusal.status,
      );
    }
  }

  Future<JsonMap> _message(ApiCall call) async {
    final JsonMap message;
    try {
      message = await call.body(invalidJson: 'Parse error');
    } on ApiError catch (error) {
      if (error.status == 413) rethrow;
      final isJson = error.message != 'Parse error';
      throw McpRefusal(
        isJson ? invalidRequest : parseError,
        isJson ? 'One message per request' : 'Parse error',
        status: 400,
      );
    }
    if (message.str('jsonrpc') != '2.0') {
      throw const McpRefusal(invalidRequest, 'Not JSON-RPC 2.0', status: 400);
    }
    return message;
  }

  /// Which way of speaking the request is in, refusing what does not add up.
  bool _isModern(ApiCall call, String method, JsonMap params) {
    final header = call.request.headers['mcp-protocol-version'];
    final version = params
        .object('_meta')
        ?.str('io.modelcontextprotocol/protocolVersion');
    if (version == null &&
        method != 'server/discover' &&
        !modernVersions.contains(header)) {
      if (method != 'initialize' &&
          header != null &&
          !handshakeVersions.contains(header)) {
        throw _unsupported(header);
      }
      return false;
    }
    final asked = version ?? header ?? '';
    if (!modernVersions.contains(asked)) throw _unsupported(asked);
    final named = decodeHeaderValue(call.request.headers['mcp-name']);
    if (header != asked ||
        call.request.headers['mcp-method'] != method ||
        method == 'tools/call' && named != params.str('name')) {
      throw const McpRefusal(
        headerMismatch,
        'The headers do not match the request',
        status: 400,
      );
    }
    return true;
  }

  static McpRefusal _unsupported(String asked) => McpRefusal(
    unsupportedVersion,
    'Unsupported protocol version',
    status: 400,
    data: {
      'supported': [...modernVersions, ...handshakeVersions],
      'requested': asked,
    },
  );

  JsonMap get _serverInfo => {
    'name': 'FlutterClaw',
    'version': _runtime.identity.version,
  };

  static const String _instructions =
      'Tools of the phone this server runs on. Some ask its owner first, so a '
      'call can take a few minutes.';

  JsonMap _result(
    ApiCall call,
    String method,
    JsonMap params, {
    required bool isModern,
  }) => switch (method) {
    'server/discover' when isModern => {
      'supportedVersions': [...modernVersions, ...handshakeVersions],
      'capabilities': {'tools': const <String, Object?>{}},
      'serverInfo': _serverInfo,
      'instructions': _instructions,
    },
    'initialize' when !isModern => {
      'protocolVersion':
          handshakeVersions.contains(params.str('protocolVersion'))
          ? params.str('protocolVersion')
          : handshakeVersions.first,
      'capabilities': {'tools': const <String, Object?>{}},
      'serverInfo': _serverInfo,
      'instructions': _instructions,
    },
    'ping' => const {},
    'tools/list' => {
      'tools': [
        for (final tool in phoneTools(_runtime, call.agent.id, call.by))
          mcpTool(tool),
      ],
      // What may be used changes with permissions and settings.
      if (isModern) ...{'ttlMs': 60000, 'cacheScope': 'private'},
    },
    _ => throw McpRefusal(
      methodNotFound,
      'Method not found',
      status: isModern ? 404 : 200,
    ),
  };

  static JsonMap _complete(JsonMap result, bool isModern) =>
      isModern ? {'resultType': 'complete', ...result} : result;

  static String _keyOf(ApiCall call, Object? id) =>
      '${call.by.id}\n${jsonEncode(id)}';

  void _cancel(ApiCall call, JsonMap message) {
    final id = message.object('params')?['requestId'];
    _calls[_keyOf(call, id)]?.cancel('The client cancelled it.');
  }

  Future<HttpReply> _callTool(
    ApiCall call,
    Object id,
    JsonMap params, {
    required bool isModern,
  }) async {
    final name = params.str('name');
    final raw = params['arguments'];
    final arguments = raw == null ? <String, Object?>{} : asJsonMap(raw);
    if (name == null || arguments == null) {
      throw const McpRefusal(
        invalidParams,
        'A call needs a name and an object',
      );
    }
    final isOffered = phoneTools(
      _runtime,
      call.agent.id,
      call.by,
    ).any((tool) => tool.name == name);
    if (!isOffered) throw McpRefusal(invalidParams, 'Unknown tool: $name');
    if (_calls.length >= maxConcurrentCalls) {
      throw const McpRefusal(internalError, 'Too many calls at once');
    }
    final key = _keyOf(call, id);
    if (_calls.containsKey(key)) {
      throw const McpRefusal(invalidRequest, 'This id is still in use');
    }
    final cancel = _life.child();
    _calls[key] = cancel;

    Future<JsonMap?> run() async {
      try {
        final result = await _runtime.tools.invoke(
          name,
          arguments,
          agentId: call.agent.id,
          by: call.by,
          cancel: cancel,
        );
        final body = await mcpResult(_runtime, result);
        return resultMessage(id, _complete(body, isModern));
      } on CancelledException {
        return null;
      } on Object catch (error, stack) {
        _log.warning('An MCP call failed', redactSecrets('$error'), stack);
        return errorMessage(id, internalError, 'The tool could not be run');
      } finally {
        _calls.remove(key);
        cancel.dispose();
      }
    }

    final accepts = call.request.headers['accept'] ?? '';
    if (!accepts.contains('text/event-stream')) {
      return HttpReply.json(
        await run() ?? errorMessage(id, internalError, 'Cancelled'),
      );
    }
    // A call may wait for the owner, so the stream keeps the line alive.
    final body = _streams.open(call);
    // Without sessions, closing the stream is how a modern client cancels.
    if (isModern) {
      unawaited(body.closed.then((_) => _calls[key]?.cancel('Gone.')));
    }
    unawaited(
      run().then((message) {
        if (message != null) {
          body.add(encodeSse(jsonEncode(message), event: 'message'));
        }
        body.close();
      }),
    );
    return ApiStreams.reply(body);
  }
}
