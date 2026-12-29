import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/service_client.dart';
import '../shared/markdown.dart';
import '../shared/rich_text.dart';
import '../shared/split.dart';
import 'telegram_api.dart';
import 'telegram_entities.dart';

const _maxText = 4096;

const _uploadTimeout = Duration(minutes: 3);

/// The topic of a group with topics in which everything is that names none.
const generalTopic = '1';

/// What sending, previews and questions share: how a chat is addressed, how
/// text is written and what happens when a group has moved.
final class TelegramRequests {
  TelegramRequests({required this._api, required this._linkPreviews});

  final TelegramApi _api;
  final bool _linkPreviews;

  /// New ids of groups that became supergroups, learned from refused requests.
  final Map<String, String> _moved = {};

  /// [markdown] in parts that fit a message each.
  List<RichText> split(String markdown) =>
      splitRichText(spellOutLinks(parseMarkdown(markdown)), limit: _maxText);

  JsonMap text(RichText part) => {
    'text': part.text,
    'entities': telegramEntities(part),
    // A preview makes Telegram fetch an address the model wrote, which can
    // carry private data out without anybody tapping it.
    'link_preview_options': {'is_disabled': !_linkPreviews},
  };

  Object chatId(String id) {
    final current = _moved[id] ?? id;
    return int.tryParse(current) ?? current;
  }

  JsonMap chat(DeliveryTarget target) => {
    'chat_id': chatId(target.chatId),
    // Messages for the General topic are sent without a topic.
    'message_thread_id': target.threadId == generalTopic
        ? null
        : int.tryParse(target.threadId ?? ''),
  };

  JsonMap reply(DeliveryTarget target) {
    final id = int.tryParse(target.replyTo ?? '');
    return id == null
        ? const {}
        : {
            'reply_parameters': {
              'message_id': id,
              'allow_sending_without_reply': true,
            },
          };
  }

  /// Calls [method], and calls it again under the new id when the group has
  /// become a supergroup. Throws like [TelegramApi.call].
  Future<TelegramReply> call(
    String method,
    JsonMap params,
    CancelToken cancel, {
    List<ServiceFile>? files,
    Duration? timeout,
  }) async {
    Future<TelegramReply> once(JsonMap params) => _api.call(
      method,
      params: params,
      files: files,
      timeout:
          timeout ??
          (files == null ? const Duration(seconds: 30) : _uploadTimeout),
      cancel: cancel,
    );
    final reply = await once(params);
    if (reply is! TelegramError || reply.migrateTo == null) return reply;
    final to = reply.migrateTo!;
    _moved['${params['chat_id']}'] = '$to';
    return once({...params, 'chat_id': to});
  }

  /// Like [call], but a refusal is thrown as a `ChannelProblem`.
  Future<TelegramOk> must(
    String method,
    JsonMap params,
    CancelToken cancel,
  ) async => switch (await call(method, params, cancel)) {
    final TelegramOk ok => ok,
    final TelegramError error => throw error.problem,
  };

  /// Replaces the content of a message. Nothing to change is not a failure.
  Future<void> edit(
    DeliveryTarget target,
    String messageId,
    JsonMap content,
    CancelToken cancel,
  ) async {
    final answer = await call('editMessageText', {
      'chat_id': chatId(target.chatId),
      'message_id': int.tryParse(messageId),
      ...content,
    }, cancel);
    if (answer is TelegramError && !answer.saysAny(const ['not modified'])) {
      throw answer.problem;
    }
  }
}
