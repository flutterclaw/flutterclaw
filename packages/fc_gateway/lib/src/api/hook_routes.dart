import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/authenticator.dart';
import '../context.dart';
import '../server/request.dart';
import 'api_call.dart';
import 'api_error.dart';
import 'api_routes.dart';
import 'idempotency.dart';

/// `POST /v1/hooks/{id}`: something happened elsewhere that a routine waits for.
///
/// Ours, next to what Hermes has. Each routine has a key of its own, which can
/// do nothing but this. What is sent reaches the agent as text from outside.
final class HookRoutes {
  HookRoutes(this._context);

  /// The runtime keeps only the beginning, as much as an agent reads.
  static const int maxBody = 256 * 1024;

  final GatewayContext _context;

  // Not a key of a client, so the server does not ask for one.
  void register(ApiRoutes routes) =>
      routes.post('/v1/hooks/{id}', _receive, isPublic: true);

  Future<HttpReply> _receive(ApiCall call) async {
    final triggers = _context.runtime.cron.triggers;
    final request = call.request;
    final id = call.arg('id');
    final key = Authenticator.bearerOf(request);
    if (key == null) return ApiError.wrongHookKey.reply;
    if (!triggers.isHookKey(id, key)) {
      await _context.auth.penalty(request.peer);
      return ApiError.wrongHookKey.reply;
    }
    request.peer.signedIn();
    final eventId = Idempotency.keyOf(request.headers);
    final List<int> bytes;
    try {
      bytes = await request.readBody(limit: maxBody);
    } on BodyTooLarge {
      throw ApiError.tooLarge;
    }
    return switch (triggers.receiveHook(
      id,
      key: key,
      body: utf8.decode(bytes, allowMalformed: true),
      eventId: eventId,
    )) {
      HookAnswer.accepted => HttpReply.json(const {
        'ok': true,
        'accepted': true,
      }, status: 202),
      HookAnswer.refused => ApiError.wrongHookKey.reply,
      HookAnswer.off => const ApiError(
        409,
        'This routine is paused',
        code: 'routine_paused',
      ).reply,
      HookAnswer.full => const ApiError(
        429,
        'Too much is waiting for this routine',
        type: 'rate_limit_error',
        code: 'rate_limit_exceeded',
        headers: {'retry-after': '600'},
      ).reply,
    };
  }
}
