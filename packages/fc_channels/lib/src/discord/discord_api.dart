import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'discord_rate_limits.dart';

/// The production REST endpoint.
const discordApiUrl = 'https://discord.com/api/v10';

/// Where the owner manages the application and its bot.
const discordPortalUrl = 'https://discord.com/developers/applications';

const discordTokenProblem =
    'Discord rejected the bot token. Open $discordPortalUrl, choose your '
    'application, open Bot, press Reset Token and enter the new token in the '
    'Discord settings.';

/// The page of one application's bot, or how to get there.
String discordIntentProblem([String? applicationId]) {
  final page = applicationId == null
      ? '$discordPortalUrl, choose your application, open Bot'
      : discordIntentPage(applicationId);
  return 'Discord does not let the bot read messages. Open $page and turn on '
      '"Message Content Intent" under Privileged Gateway Intents.';
}

/// Where the owner turns that on.
String discordIntentPage([String? applicationId]) => applicationId == null
    ? discordPortalUrl
    : '$discordPortalUrl/$applicationId/bot';

/// Discord asked to wait longer than the caller can.
final class DiscordRateLimited implements Exception {
  const DiscordRateLimited(this.retryAfter);

  final Duration retryAfter;

  @override
  String toString() => 'Discord asks to wait ${retryAfter.inSeconds} s';
}

/// REST v10 with the bot token and the rate limits Discord announces.
final class DiscordApi {
  DiscordApi(this._setup, {required String baseUrl})
    : _base = Uri.parse(baseUrl),
      _limits = DiscordRateLimits(_setup.clock);

  /// Longest wait for a rate limit before giving the caller the decision.
  static const patience = Duration(seconds: 10);

  final ChannelSetup _setup;
  final Uri _base;
  final DiscordRateLimits _limits;

  String get token => _setup.field('token');

  /// [segments] are escaped one by one, so an id cannot add a path of its own.
  Uri url(List<String> segments, [Map<String, String>? query]) => _base.replace(
    pathSegments: [..._base.pathSegments, ...segments],
    queryParameters: query,
  );

  /// Calls one route, waiting as long as its bucket asks.
  ///
  /// A 429 is retried here because Discord certainly did nothing then. Throws
  /// [DiscordRateLimited], [ServiceUnreachable] or [CancelledException];
  /// every other status is returned. [authorized] is false for the routes
  /// whose path carries its own token.
  Future<ServiceReply> call(
    String method,
    List<String> segments, {
    Map<String, String>? query,
    Object? json,
    Map<String, String>? form,
    List<ServiceFile>? files,
    bool authorized = true,
    Duration maxWait = patience,
    Duration timeout = const Duration(seconds: 20),
    required CancelToken cancel,
  }) async {
    final route = DiscordRoute.of(method, segments);
    for (var attempt = 0; ; attempt++) {
      final wait = _limits.waitFor(route);
      if (wait > maxWait) throw DiscordRateLimited(wait);
      if (wait > Duration.zero) await cancel.delay(wait);
      final reply = await _setup.http.send(
        method,
        url(segments, query),
        headers: {
          'user-agent':
              'DiscordBot (https://github.com/flutterclaw/flutterclaw, 2.0)',
          if (authorized) 'authorization': 'Bot $token',
        },
        json: json,
        form: form,
        files: files,
        timeout: timeout,
        cancel: cancel,
      );
      final blocked = _limits.note(route, reply);
      if (reply.status != 429) return reply;
      if (blocked > maxWait || attempt >= 2) throw DiscordRateLimited(blocked);
    }
  }

  /// The bot itself.
  Future<ChannelAccount> account(CancelToken cancel) async {
    final user = await read(['users', '@me'], cancel);
    final id = user.str('id') ?? '';
    return ChannelAccount(id: id, name: '@${user.str('username') ?? id}');
  }

  /// The object at [segments]. Throws a [ChannelProblem] without an answer.
  Future<JsonMap> read(List<String> segments, CancelToken cancel) async {
    final ServiceReply reply;
    try {
      reply = await call('GET', segments, cancel: cancel);
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Discord is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    } on DiscordRateLimited catch (error) {
      throw ChannelProblem.passing(
        '$error',
        fault: ChannelFault.rateLimited,
        retryAfter: error.retryAfter,
      );
    }
    if (reply.status == 401) {
      throw const ChannelProblem.needsOwner(
        discordTokenProblem,
        fault: ChannelFault.tokenRejected,
      );
    }
    if (!reply.isOk) {
      throw ChannelProblem.passing('Discord answered HTTP ${reply.status}');
    }
    return reply.json;
  }
}
