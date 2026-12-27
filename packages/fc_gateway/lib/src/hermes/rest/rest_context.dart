import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../../auth/authenticator.dart';
import '../../auth/client_record.dart';
import '../../context.dart';
import '../../server/request.dart';
import '../../server/route_table.dart';
import '../encode/names.dart';
import 'rest_error.dart';

final Logger _log = Logger('fc.gateway.hermes');

/// Names Hermes accepts for a profile.
final RegExp _profileName = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

/// A handler of a route that needs a credential.
typedef RestHandler = FutureOr<HttpReply> Function(
  GatewayRequest request,
  Map<String, String> args,
);

/// What the REST routes share: the runtime, who asks, and one place that turns
/// failures into answers.
final class RestContext {
  RestContext(
    this.gateway, {
    required this.public,
    required this.private,
    required this._callerOf,
  });

  final GatewayContext gateway;

  /// Routes for clients that have not signed in.
  final RouteTable public;

  /// Routes that need a credential.
  final RouteTable private;
  final Caller Function(GatewayRequest request) _callerOf;

  ClawRuntime get runtime => gateway.runtime;

  Caller callerOf(GatewayRequest request) => _callerOf(request);

  /// For public routes, which answer anyone but say more to clients that have
  /// signed in.
  bool isSignedIn(GatewayRequest request) =>
      gateway.auth.ofRequest(request) is Authenticated;

  /// Registers a private route.
  void on(String method, String pattern, RestHandler handler) =>
      private.add(method, pattern, guarded(handler));

  /// Like [on] for a route that changes settings, agents, providers, skills or
  /// servers: only callers that may administer reach it.
  void admin(String method, String pattern, RestHandler handler) =>
      on(method, pattern, (request, args) {
        requireAdmin(callerOf(request));
        return handler(request, args);
      });

  /// Wraps [handler] so that every expected failure becomes an answer, and no
  /// text of an exception leaves the phone.
  RestHandler guarded(RestHandler handler) => (request, args) async {
    try {
      return await handler(request, args);
    } on RestError catch (error) {
      return error.reply;
    } on RuntimeRefusal catch (refusal) {
      return HttpReply.json({
        'detail': refusal.detail ?? refusal.reason.token,
      }, status: statusOfRefusal(refusal.reason));
    } on BodyTooLarge {
      return const RestError(413, 'Request body too large').reply;
    } on BodyInterrupted {
      return const RestError.badRequest('The request was cut off.').reply;
    } on LlmException catch (error) {
      _log.info(
        'A provider refused a request of a client: ${error.failure.name}',
      );
      return const RestError.badRequest(
        'The model provider refused the request.',
      ).reply;
    } on Object catch (error, stack) {
      // The type only: the message may quote user data.
      _log.severe('A route failed: ${error.runtimeType}', null, stack);
      return const RestError(500, 'Internal server error').reply;
    }
  };

  static void requireAdmin(Caller caller) {
    if (!caller.principal.canAdminister) {
      throw const RestError(403, 'permission_denied');
    }
  }

  /// The agent that the `profile` parameter of a request means. Absent, empty
  /// and `current` mean the default agent.
  AgentProfile agentOfProfile(String? profile) {
    final name = profile?.trim().toLowerCase() ?? '';
    if (name.isEmpty || name == 'current') return runtime.agents.defaultAgent;
    if (!_profileName.hasMatch(name)) {
      throw const RestError.badRequest('Invalid profile name.');
    }
    return agentNamed(runtime, name) ??
        (throw RestError.notFound("Profile '$name' does not exist."));
  }

  AgentProfile agentOfRequest(GatewayRequest request) =>
      agentOfProfile(request.query['profile']);
}
