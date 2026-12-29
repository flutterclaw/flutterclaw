import 'package:fc_core/fc_core.dart';

import 'package:fc_runtime/fc_runtime.dart' show MessageAct;

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'discord_adapter.dart';
import 'discord_api.dart';

/// Discord, through a bot of the owner: gateway for receiving, REST for
/// sending.
final class DiscordChannel implements ChannelKind {
  const DiscordChannel({
    this.apiUrl = discordApiUrl,
    this.identifySpacing = const Duration(seconds: 5),
    this.stepTimeout = const Duration(seconds: 20),
  });

  /// `GATEWAY_MESSAGE_CONTENT` and its limited form for unverified bots.
  static const _messageContentFlags = 1 << 18 | 1 << 19;

  final String apiUrl;

  /// Shortest time between two identifies.
  final Duration identifySpacing;

  /// How long each step of connecting may take.
  final Duration stepTimeout;

  @override
  String get id => 'discord';

  @override
  String get name => 'Discord';

  @override
  ChannelTraits get traits => const ChannelTraits(
    directPreview: PreviewSupport.message,
    groupPreview: PreviewSupport.message,
    // Discord allows about five edits in five seconds per channel.
    previewInterval: Duration(milliseconds: 1500),
    // The sign disappears after ten seconds.
    typingInterval: Duration(seconds: 8),
    hasButtons: true,
    changes: {...MessageAct.values},
  );

  @override
  List<ChannelField> get fields => const [
    ChannelField(
      key: 'token',
      label: 'Bot token',
      help:
          'At $discordPortalUrl create an application and open Bot: press '
          'Reset Token and copy it, and turn on Message Content Intent. Invite '
          'the bot with a link from OAuth2 > URL Generator with the scopes bot '
          'and applications.commands and the permissions View Channels, Send '
          'Messages, Send Messages in Threads, Attach Files and Read Message '
          'History.',
      isSecret: true,
    ),
  ];

  @override
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel) async {
    final api = DiscordApi(setup, baseUrl: apiUrl);
    if (api.token.isEmpty) {
      throw const ChannelProblem.needsOwner(
        'Enter the bot token in the Discord settings.',
        fault: ChannelFault.incomplete,
      );
    }
    final user = await _get(api, ['users', '@me'], cancel);
    final application = await _get(api, ['applications', '@me'], cancel);
    final flags = application.integer('flags') ?? 0;
    if (flags & _messageContentFlags == 0) {
      throw ChannelProblem.needsOwner(
        discordIntentProblem(application.str('id')),
        fault: ChannelFault.messageContentIntent,
        details: [discordIntentPage(application.str('id'))],
      );
    }
    final id = user.str('id') ?? '';
    return ChannelAccount(id: id, name: '@${user.str('username') ?? id}');
  }

  static Future<JsonMap> _get(
    DiscordApi api,
    List<String> segments,
    CancelToken cancel,
  ) async {
    final ServiceReply reply;
    try {
      reply = await api.call('GET', segments, cancel: cancel);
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

  @override
  ChannelAdapter open(ChannelSetup setup) => DiscordAdapter(
    setup,
    apiUrl: apiUrl,
    identifySpacing: identifySpacing,
    stepTimeout: stepTimeout,
  );
}
