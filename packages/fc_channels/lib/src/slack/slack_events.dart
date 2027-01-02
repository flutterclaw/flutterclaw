import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import '../adapter/thread_history.dart';
import 'slack_blocks.dart';
import 'slack_commands.dart';
import 'slack_files.dart';
import 'slack_names.dart';
import 'slack_text.dart';

/// The bot, as `auth.test` describes it.
typedef SlackIdentity = ({String userId, String? botId, String name});

/// Prefix of the `action_id` of the buttons the app makes.
const slackActionPrefix = 'fc_';

/// Messages people write. Edits, deletions and notices have other subtypes.
const _conversational = {
  null,
  'bot_message',
  'file_share',
  'me_message',
  'thread_broadcast',
};

/// Turns the payloads of Socket Mode envelopes into [ChannelEvent]s.
final class SlackEvents {
  SlackEvents(this._files, this._names, this._clock);

  final Clock _clock;
  final SlackFiles _files;
  final SlackNames _names;

  /// A `message` or `app_mention` event. Null for what the bot wrote itself and
  /// for what is not a message.
  ///
  /// The same message arrives as both events when it mentions the bot, so the
  /// id of the event is made of the channel and the time of the message.
  ///
  /// [commands] are those that can be meant in a thread.
  Future<MessageReceived?> message(
    JsonMap event, {
    required SlackIdentity me,
    List<CommandInfo> Function()? commands,
    required CancelToken cancel,
  }) async {
    final channel = event.str('channel');
    final ts = event.str('ts');
    final subtype = event.str('subtype');
    if (channel == null || ts == null || event.flag('hidden')) return null;
    if (!_conversational.contains(subtype)) return null;
    final userId = event.str('user');
    final botId = event.str('bot_id');
    // Its own messages come back as events.
    if (_isOwn(event, me)) return null;
    final senderId = userId ?? botId;
    if (senderId == null) return null;

    final written = event.text('text');
    final own = ownBlocks(event);
    // Apps may send only blocks.
    final raw = written ?? textOfBlocks(own);
    final tables = written == null ? '' : tablesIn(own);
    final shared = [
      for (final attachment in event.objects('attachments'))
        if (attachment.flag('is_share')) attachment,
    ];
    final sharedFiles = _withoutDoubles([
      for (final attachment in shared) ...attachment.objects('files'),
    ]);
    // Slack can name a file of a forwarded message among those of the sender.
    final sharedIds = {for (final json in sharedFiles) ?json.str('id')};
    final ownFiles = [
      for (final json in event.objects('files'))
        if (!sharedIds.contains(json.str('id'))) json,
    ];
    final files = [
      for (final json in [...ownFiles, ...sharedFiles]) ?_files.file(json),
    ];
    // Files that cannot be downloaded are at least named.
    final unreachable = [
      for (final json in ownFiles)
        if (json.str('mode') == 'external') SlackFiles.nameOfUnreachable(json),
    ];
    if (raw.isEmpty && files.isEmpty && unreachable.isEmpty && shared.isEmpty) {
      return null;
    }
    final sharedTexts = [for (final it in shared) _sharedText(it)];

    // Together, because Slack waits three seconds for the acknowledgment.
    final people = {
      ?userId,
      ...[raw, tables, ...sharedTexts].expand(mentionedUsers).take(5),
    }..remove(me.userId);
    final users = Map.fromIterables(
      people,
      await Future.wait([for (final id in people) _names.lookUp(id, cancel)]),
    );
    final user = users[userId];
    String plain(String text) =>
        slackToText(text, botUserId: me.userId, name: _names.nameOf);
    final text = plain(raw);
    final isDirect = _isDirect(channel, event.str('channel_type'));
    final threadTs = event.str('thread_ts');
    final isInThread = threadTs != null && threadTs != ts;
    return MessageReceived(
      id: '$channel:$ts',
      messageId: ts,
      chat: ChatRef(
        id: channel,
        kind: isDirect ? ChatKind.direct : ChatKind.group,
        threadId: isInThread ? threadTs : null,
      ),
      sender: SenderRef(
        id: senderId,
        name: user?.name ?? event.str('username'),
        handle: user?.handle,
        isBot:
            botId != null || senderId == 'USLACKBOT' || (user?.isBot ?? false),
      ),
      at: _time(ts),
      text:
          (isInThread && text.startsWith('!')
              ? markedLine(text, commands?.call() ?? const [])
              : null) ??
          [
            text,
            plain(tables),
            ...unreachable,
          ].where((it) => it.isNotEmpty).join('\n'),
      files: files,
      forwarded: [
        for (final (index, attachment) in shared.indexed)
          ForwardedMessage(
            text: [
              plain(sharedTexts[index]),
              for (final json in attachment.objects('files'))
                if (_files.file(json) == null)
                  SlackFiles.nameOfUnreachable(json),
            ].where((it) => it.isNotEmpty).join('\n'),
            authorName: attachment.text('author_name'),
          ),
      ],
      isForUs:
          isDirect ||
          mentionsUser(raw, me.userId) ||
          event.str('parent_user_id') == me.userId,
      isForOthers:
          !isDirect && !mentionsUser(raw, me.userId) && namesOthers(raw),
    );
  }

  /// A message that was fetched and is not an event, also one of the bot. Null
  /// when it says nothing.
  Future<EarlierMessage?> earlier(
    JsonMap json, {
    required SlackIdentity me,
    required CancelToken cancel,
  }) async {
    final ts = json.str('ts');
    if (ts == null || !_isOwn(json, me)) {
      final received = await message(json, me: me, cancel: cancel);
      return received == null ? null : EarlierMessage.from(received);
    }
    return EarlierMessage(
      id: ts,
      text: slackToText(
        json.str('text') ?? '',
        botUserId: me.userId,
        name: _names.nameOf,
      ),
    );
  }

  static bool _isOwn(JsonMap event, SlackIdentity me) {
    final botId = event.str('bot_id');
    return event.str('user') == me.userId ||
        (botId != null && botId == me.botId);
  }

  /// A slash command. [commands] are those of the agent.
  MessageReceived? command(JsonMap payload, List<CommandInfo> commands) {
    final channel = payload.str('channel_id');
    final userId = payload.str('user_id');
    final name = payload.str('command');
    final trigger = payload.str('trigger_id');
    if (channel == null || userId == null || name == null || trigger == null) {
      return null;
    }
    final input = (payload.str('text') ?? '').trim();
    final threadTs = payload.str('thread_ts');
    return MessageReceived(
      id: 'cmd:$trigger',
      chat: ChatRef(
        id: channel,
        kind: _isDirect(channel, null) ? ChatKind.direct : ChatKind.group,
        threadId: threadTs,
      ),
      sender: SenderRef(
        id: userId,
        name: _names.nameOf(userId),
        handle: payload.str('user_name'),
      ),
      // Slack does not say when a command was used.
      at: _clock.now(),
      text: name == slackCommand
          ? lineOf(input, commands)
          : '$name $input'.trimRight(),
      isUnseen: true,
    );
  }

  /// A tap on one of the buttons of the app.
  ButtonPressed? action(JsonMap payload) {
    if (payload.str('type') != 'block_actions') return null;
    final action = payload.objects('actions').firstOrNull;
    final container = payload.object('container');
    final user = payload.object('user');
    final channel =
        payload.object('channel')?.str('id') ?? container?.str('channel_id');
    final userId = user?.str('id');
    final value = action?.str('value');
    if (action == null || channel == null || userId == null || value == null) {
      return null;
    }
    if (!(action.str('action_id') ?? '').startsWith(slackActionPrefix)) {
      return null;
    }
    final message = payload.object('message');
    final messageTs = message?.str('ts') ?? container?.str('message_ts');
    final threadTs = message?.str('thread_ts') ?? container?.str('thread_ts');
    final actionTs = action.str('action_ts') ?? '';
    return ButtonPressed(
      id: 'act:$channel:$messageTs:$userId:$actionTs',
      chat: ChatRef(
        id: channel,
        kind: _isDirect(channel, null) ? ChatKind.direct : ChatKind.group,
        threadId: threadTs == messageTs ? null : threadTs,
      ),
      sender: SenderRef(
        id: userId,
        name: user?.str('name') ?? _names.nameOf(userId),
        handle: user?.str('username'),
      ),
      at: _time(actionTs),
      value: value,
      messageId: messageTs,
    );
  }

  /// What stands in a message that the sender forwarded. Empty when it has only
  /// files.
  static String _sharedText(JsonMap attachment) {
    final blocks = sharedBlocks(attachment);
    final text = attachment.text('text');
    if (text != null) {
      return [text, tablesIn(blocks)].where((it) => it.isNotEmpty).join('\n');
    }
    final inBlocks = textOfBlocks(blocks);
    return inBlocks.isNotEmpty || attachment.objects('files').isNotEmpty
        ? inBlocks
        : attachment.text('fallback') ?? '';
  }

  static List<JsonMap> _withoutDoubles(List<JsonMap> files) {
    final seen = <String>{};
    return [
      for (final json in files)
        if (json.str('id') case final id? when seen.add(id)) json,
    ];
  }

  /// `channel_type` is missing in mentions and interactions; the ids of direct
  /// messages start with D.
  static bool _isDirect(String channel, String? type) =>
      type == 'im' || channel.startsWith('D');

  static DateTime _time(String ts) =>
      dateTimeFromEpochSeconds(double.tryParse(ts) ?? 0);
}
