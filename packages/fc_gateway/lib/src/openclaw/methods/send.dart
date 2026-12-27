import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../auth/scopes.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import 'method_table.dart';
import 'model_input.dart';

/// Adds `send`, which writes to a chat of a messaging channel without asking
/// the agent.
void registerSend(MethodTable table, OpenClawHub hub) =>
    table.add('send', _ChannelSender(hub).send, scope: Scope.write);

final class _ChannelSender {
  _ChannelSender(this._hub);

  final OpenClawHub _hub;

  /// Answers by the key of the request, oldest first, so that a repeated one
  /// does not send the text again.
  final Map<String, Future<JsonMap>> _sent = {};
  static const int _maxSent = 200;

  Future<JsonMap> send(MethodCall call) async {
    final params = call.params..require(const ['to', 'idempotencyKey']);
    refuseFields(params, const [
      'mediaUrl',
      'mediaUrls',
      'buffer',
      'asVoice',
      'gifPlayback',
      'parseMode',
    ]);
    final to = params.requireStr('to').trim();
    final text = params.str('message') ?? '';
    if (text.trim().isEmpty) {
      throw const OpenClawError.invalid(
        'invalid send params: text or media is required',
      );
    }
    final channels = _hub.context.runtime.channels;
    if (channels == null) throw _noChannels;
    final channel = _channel(channels, params.str('channel')?.trim() ?? '');
    final runId = params.requireStr('idempotencyKey');
    final key = '${call.principal.id} $runId';
    if (_sent[key] case final earlier?) return earlier;
    final answer = _deliver(
      channels,
      runId,
      OutgoingMessage(
        target: DeliveryTarget(
          channel: channel,
          chatId: to,
          threadId: params.str('threadId'),
          replyTo: params.str('replyToId'),
        ),
        text: text,
        isSilent: params.flag('silent'),
      ),
    );
    _sent[key] = answer;
    if (_sent.length > _maxSent) unawaited(_sent.remove(_sent.keys.first));
    try {
      return await answer;
    } on OpenClawError catch (error) {
      // The client may try again, unless the message may have arrived.
      if (error.retryable ?? true) unawaited(_sent.remove(key));
      rethrow;
    }
  }

  static const OpenClawError _noChannels = OpenClawError.invalid(
    'Channel is required (no configured channels detected).',
  );

  static String _channel(ChannelHub channels, String wanted) {
    final ready = [
      for (final channel in channels.channels)
        if (channels.canSend(channel.id)) channel.id,
    ];
    if (wanted.isEmpty) {
      if (ready.length == 1) return ready.single;
      if (ready.isEmpty) throw _noChannels;
      throw OpenClawError.invalid(
        'Channel is required when multiple channels are configured: '
        '${ready.join(', ')}',
      );
    }
    if (!channels.channels.any((channel) => channel.id == wanted)) {
      throw OpenClawError.invalid('unsupported channel: $wanted');
    }
    if (!ready.contains(wanted)) {
      throw OpenClawError.unavailable('$wanted is not connected');
    }
    return wanted;
  }

  static Future<JsonMap> _deliver(
    ChannelHub channels,
    String runId,
    OutgoingMessage message,
  ) async {
    final outcome = await channels.send(message);
    final channel = message.target.channel;
    return switch (outcome) {
      SendSucceeded(:final externalIds) => {
        'runId': runId,
        'messageId': externalIds.lastOrNull ?? '',
        'channel': channel,
        'chatId': message.target.chatId,
      },
      SendDeferred(:final retryAfter) => throw OpenClawError.unavailable(
        '$channel cannot send right now',
        retryable: true,
        retryAfter: retryAfter,
      ),
      SendRefused() => throw OpenClawError.unavailable(
        '$channel did not take the message',
      ),
      // Not retryable: it may have arrived.
      SendUncertain() => throw OpenClawError.unavailable(
        '$channel did not say whether the message arrived',
        retryable: false,
      ),
    };
  }
}
