import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../auth/authenticator.dart';
import '../context.dart';
import '../mcp/mcp_endpoint.dart';
import '../server/module.dart';
import '../server/request.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'api_streams.dart';
import 'completion_routes.dart';
import 'conversations.dart';
import 'discovery_routes.dart';
import 'hook_routes.dart';
import 'idempotency.dart';
import 'job_routes.dart';
import 'response_routes.dart';
import 'run_book.dart';
import 'run_routes.dart';
import 'session_access.dart';
import 'session_chat_routes.dart';
import 'session_history_routes.dart';
import 'session_routes.dart';
import 'sse_body.dart';
import 'task_routes.dart';
import 'task_starter.dart';
import 'turn_desk.dart';

final Logger _log = Logger('fc.gateway.api');

/// The API server of Hermes and MCP, on its own port.
final class ApiServerModule implements GatewayModule {
  ApiServerModule(
    this._context, {
    int maxConcurrentRuns = 2,
    Heartbeat? heartbeat,
  }) : _desk = TurnDesk(_context.runtime, maxConcurrent: maxConcurrentRuns),
       _streams = ApiStreams(_context, heartbeat: heartbeat) {
    _mcp = McpEndpoint(_context, _streams)..register(_routes);
    final runtime = _context.runtime;
    final access = _access = SessionAccess(runtime);
    final book = RunBook(runtime, _context.clock);
    final conversations = Conversations(runtime, access, _context.clock);
    final idempotency = Idempotency(runtime, _context.clock);
    DiscoveryRoutes(runtime, _desk, _context.clock).register(_routes);
    SessionRoutes(runtime, access).register(_routes);
    JobRoutes(runtime, _context.clock).register(_routes);
    HookRoutes(_context).register(_routes);
    tasks = TaskStarter(_desk, conversations);
    TaskRoutes(tasks, idempotency).register(_routes);
    SessionHistoryRoutes(runtime, access).register(_routes);
    SessionChatRoutes(
      _context,
      desk: _desk,
      book: book,
      access: access,
      streams: _streams,
    ).register(_routes);
    RunRoutes(
      _context,
      desk: _desk,
      book: book,
      access: access,
      conversations: conversations,
      idempotency: idempotency,
      streams: _streams,
    ).register(_routes);
    CompletionRoutes(
      _context,
      desk: _desk,
      book: book,
      conversations: conversations,
      idempotency: idempotency,
      streams: _streams,
    ).register(_routes);
    _responses = ResponseRoutes(
      _context,
      desk: _desk,
      access: access,
      conversations: conversations,
      idempotency: idempotency,
      streams: _streams,
    )..register(_routes);
  }

  final GatewayContext _context;
  final TurnDesk _desk;
  final ApiStreams _streams;
  final ApiRoutes _routes = ApiRoutes();
  late final McpEndpoint _mcp;
  late final SessionAccess _access;
  late final ResponseRoutes _responses;

  /// Also for programs of version 1 that use its WebSocket.
  late final TaskStarter tasks;

  /// Every route as `METHOD /pattern`.
  List<String> get routes => _routes.patterns;

  @override
  Future<HttpReply?> handle(GatewayRequest request) async {
    try {
      return await _answer(request);
    } on ApiError catch (error) {
      return error.reply;
    } on RuntimeRefusal catch (refusal) {
      return ApiError.of(refusal).reply;
    } on BodyInterrupted {
      rethrow;
    } on Object catch (error, stack) {
      _log.severe('An API request failed', redactSecrets('$error'), stack);
      return const ApiError(
        500,
        'Internal server error',
        type: 'server_error',
      ).reply;
    }
  }

  Future<HttpReply> _answer(GatewayRequest request) async {
    var segments = request.segments;
    String? profile;
    if (segments.length >= 2 && segments.first == 'p') {
      profile = segments[1].toLowerCase();
      segments = segments.sublist(2);
    }
    final found = _routes.find(request.method, segments);
    if (found == null) return _routes.miss(request.method, segments);
    final isPublic = found.route.isPublic;
    final auth = isPublic ? null : _context.auth.ofApiKey(request);
    if (auth is BadCredential) await _context.auth.penalty(request.peer);
    if (auth != null && auth is! Authenticated) {
      return ApiError.unauthorized.reply;
    }
    final agent = _agentOf(profile);
    if (agent == null) return ApiError.unknownProfile.reply;
    return found.route.handler(
      ApiCall(request, caller: auth?.caller, agent: agent, args: found.args),
    );
  }

  /// `hermes peer` assumes a profile called `hermes` when nobody names one.
  AgentProfile? _agentOf(String? profile) {
    final agents = _context.runtime.agents;
    return switch (profile) {
      null => agents.defaultAgent,
      'default' || 'hermes' => agents.find(profile) ?? agents.defaultAgent,
      _ => agents.find(profile),
    };
  }

  @override
  UpgradeDecision? upgrade(GatewayRequest request) => null;

  @override
  Future<void> close() async {
    _mcp.close();
    _desk.close();
    _streams.closeAll();
    await _access.close();
    await _responses.close();
  }
}
