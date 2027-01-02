import 'package:fc_core/fc_core.dart';

import 'package:fc_runtime/fc_runtime.dart' show MessageAct;

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'slack_adapter.dart';
import 'slack_api.dart';
import 'slack_manifest.dart';

export 'slack_manifest.dart' show slackAppManifest, slackBotScopes;

/// Slack, through an app of the owner: Socket Mode for receiving, the Web API
/// for sending.
final class SlackChannel implements ChannelKind {
  const SlackChannel({this.apiUrl = slackApiUrl});

  final String apiUrl;

  @override
  String get id => 'slack';

  @override
  String get name => 'Slack';

  @override
  ChannelTraits get traits => const ChannelTraits(
    canQuote: false,
    directPreview: PreviewSupport.message,
    groupPreview: PreviewSupport.message,
    // chat.update allows about fifty calls a minute.
    previewInterval: Duration(milliseconds: 1500),
    hasButtons: true,
    canSync: true,
    changes: {...MessageAct.values},
    threadsAreTalks: true,
    answersInThreads: true,
  );

  @override
  List<ChannelField> get fields => const [
    ChannelField(
      key: 'bot_token',
      label: 'Bot token',
      help:
          'At $slackAppsUrl press Create New App > From a manifest and paste '
          'the manifest, which sets the scopes and events. Then install the '
          'app to your workspace and copy the Bot User OAuth Token from OAuth '
          '& Permissions.',
      isSecret: true,
      example: 'xoxb-…',
    ),
    ChannelField(
      key: 'app_token',
      label: 'App-level token',
      help:
          'In the same app, under Basic Information > App-Level Tokens, press '
          'Generate Token and Scopes, add the scope connections:write and copy '
          'the token.',
      isSecret: true,
      example: 'xapp-…',
    ),
  ];

  @override
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel) async {
    final api = SlackApi(setup, baseUrl: apiUrl);
    if (!api.botToken.startsWith('xoxb-')) {
      throw const ChannelProblem.needsOwner(
        'The bot token starts with xoxb-. Copy the Bot User OAuth Token from '
        'OAuth & Permissions.',
        fault: ChannelFault.malformed,
        details: ['bot_token'],
      );
    }
    if (!api.appToken.startsWith('xapp-')) {
      throw const ChannelProblem.needsOwner(
        'The app-level token starts with xapp-. Create one under Basic '
        'Information > App-Level Tokens.',
        fault: ChannelFault.malformed,
        details: ['app_token'],
      );
    }
    final identity = await _call(api, 'auth.test', cancel);
    final granted = identity.headers['x-oauth-scopes'];
    if (granted != null) {
      final scopes = {for (final it in granted.split(',')) it.trim()};
      final missing = [
        for (final it in slackBotScopes)
          if (!scopes.contains(it)) it,
      ];
      if (missing.isNotEmpty) {
        throw ChannelProblem.needsOwner(
          'The Slack app lacks the scopes ${missing.join(', ')}. Add them at '
          '$slackAppsUrl and install the app to the workspace again.',
          fault: ChannelFault.scopesMissing,
          details: missing,
        );
      }
    }
    await _call(api, 'apps.connections.open', cancel, withAppToken: true);
    final body = identity.json;
    final userId = body.str('user_id') ?? '';
    return ChannelAccount(id: userId, name: '@${body.str('user') ?? userId}');
  }

  static Future<ServiceReply> _call(
    SlackApi api,
    String method,
    CancelToken cancel, {
    bool withAppToken = false,
  }) async {
    try {
      return await api.call(method, withAppToken: withAppToken, cancel: cancel);
    } on SlackError catch (error) {
      throw error.toProblem();
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        'Slack is unreachable: ${error.reason}',
        fault: ChannelFault.unreachable,
      );
    }
  }

  @override
  ChannelAdapter open(ChannelSetup setup) =>
      SlackAdapter(setup, apiUrl: apiUrl);
}
