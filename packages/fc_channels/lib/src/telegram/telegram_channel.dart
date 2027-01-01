import 'package:fc_core/fc_core.dart';

import 'package:fc_runtime/fc_runtime.dart' show MessageAct;

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'telegram_adapter.dart';
import 'telegram_api.dart';
import 'telegram_changes.dart';
import 'telegram_live.dart';
import 'telegram_outbound.dart';
import 'telegram_requests.dart';

/// Telegram, through a bot the owner creates with @BotFather.
///
/// Link previews are off unless the owner turns them on, because Telegram
/// fetches the address to make one, which an answer written by a model can use
/// to send private data away.
final class TelegramChannel implements ChannelKind {
  const TelegramChannel({this.baseUrl = 'https://api.telegram.org'});

  /// Of the Bot API, or of a self-hosted Bot API server.
  final String baseUrl;

  @override
  String get id => 'telegram';

  @override
  String get name => 'Telegram';

  @override
  ChannelTraits get traits => const ChannelTraits(
    directPreview: PreviewSupport.draft,
    groupPreview: PreviewSupport.message,
    // How often a draft is redrawn. Messages of a group are edited less often,
    // see `TelegramLive`.
    previewInterval: Duration(milliseconds: 800),
    typingInterval: Duration(seconds: 4),
    hasButtons: true,
    canSync: true,
    changes: {...MessageAct.values},
    canStartWithCode: true,
  );

  @override
  List<ChannelField> get fields => const [
    ChannelField(
      key: 'token',
      label: 'Bot token',
      help:
          'In Telegram, write to @BotFather, send /newbot and copy the token '
          'it gives you.',
      isSecret: true,
      example: '123456789:AAE...',
    ),
    ChannelField.toggle(
      key: 'remove_webhook',
      label: 'Use the bot only here',
      help:
          'For a bot that was used by a service which set a webhook and should '
          'stop sending there.',
    ),
    ChannelField.toggle(
      key: 'link_previews',
      label: 'Link previews',
      help:
          'Shows previews of links. Telegram then opens every address in an '
          'answer.',
    ),
  ];

  @override
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel) async {
    final api = _api(setup);
    try {
      final (_, account) = await identify(api, cancel);
      if (!setup.isOn('remove_webhook')) {
        final reply = await api.call('getWebhookInfo', cancel: cancel);
        if (reply is TelegramError) throw reply.problem;
        if ((reply as TelegramOk).object.text('url') != null) {
          throw TelegramError(409, 'webhook').problem;
        }
      }
      return account;
    } on ServiceUnreachable catch (error) {
      throw ChannelProblem.passing(
        error.reason,
        fault: ChannelFault.unreachable,
      );
    }
  }

  @override
  TelegramAdapter open(ChannelSetup setup) {
    final api = _api(setup);
    final requests = TelegramRequests(
      api: api,
      linkPreviews: setup.isOn('link_previews'),
    );
    return TelegramAdapter(
      api: api,
      outbound: TelegramOutbound(requests: requests, phrases: setup.phrases),
      live: TelegramLive(
        requests: requests,
        clock: setup.clock,
        random: setup.random,
      ),
      changes: TelegramChanges(requests: requests, phrases: setup.phrases),
      clock: setup.clock,
      removeWebhook: setup.isOn('remove_webhook'),
    );
  }

  TelegramApi _api(ChannelSetup setup) => TelegramApi(
    http: setup.http,
    token: setup.field('token'),
    base: Uri.parse(baseUrl),
  );
}
