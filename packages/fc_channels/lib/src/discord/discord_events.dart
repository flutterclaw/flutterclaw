import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import 'discord_directory.dart';
import 'discord_files.dart';

final _log = Logger('fc.channels.discord');

const _voiceMessageFlag = 1 << 13;
const _forwardReference = 1;

/// Turns dispatch events into [ChannelEvent]s.
final class DiscordEvents {
  DiscordEvents(this._directory, this._files);

  final DiscordDirectory _directory;
  final DiscordFiles _files;

  /// A `MESSAGE_CREATE`. Null for what the bot wrote itself and for messages
  /// without anything a person put there.
  ///
  /// [onSight] hears from messages of which Discord leaves the text away when
  /// the bot may not read them, and whether the text was there.
  Future<MessageReceived?> message(
    JsonMap data, {
    required String botId,
    required CancelToken cancel,
    void Function({required bool hasText})? onSight,
  }) async {
    final id = data.str('id');
    final channelId = data.str('channel_id');
    final author = data.object('author');
    final type = data.integer('type') ?? 0;
    // 0 is a message and 19 a reply; the rest are notices of Discord.
    if (id == null || channelId == null || author == null) return null;
    if (author.str('id') == botId || (type != 0 && type != 19)) return null;
    final guildId = data.str('guild_id');

    final mentions = data.objects('mentions');
    final botRole = _directory.botRole(guildId);
    final isMentioned =
        mentions.any((it) => it.str('id') == botId) ||
        (botRole != null && data.strings('mention_roles').contains(botRole));
    final quoted = _quoted(data.object('referenced_message'), botId);

    final isForwarded =
        data.object('message_reference')?.integer('type') == _forwardReference;
    final forwarded = isForwarded
        ? [
            for (final it in data.objects('message_snapshots'))
              ?it.object('message'),
          ]
        : const <JsonMap>[];
    final content = data.str('content') ?? '';
    // Private messages and those that name the bot always come with the text.
    final tells = guildId != null && !isMentioned;
    if (tells && content.isNotEmpty) onSight?.call(hasText: true);
    final isVoiceNote = (data.integer('flags') ?? 0) & _voiceMessageFlag != 0;
    final files = [
      for (final source in [data, ...forwarded])
        for (final attachment in source.objects('attachments'))
          _files.file(
            attachment,
            channelId: channelId,
            messageId: id,
            isVoiceNote: isVoiceNote,
          ),
    ];
    final stickers = [
      for (final sticker in data.objects('sticker_items'))
        '[sticker: ${sticker.str('name') ?? '?'}]',
    ];

    if (content.isEmpty &&
        files.isEmpty &&
        stickers.isEmpty &&
        !forwarded.any((it) => it.text('content') != null)) {
      if (data.list('embeds').isEmpty &&
          data.list('components').isEmpty &&
          data['poll'] == null) {
        _log.warning(
          'A message arrived without content. Check that Message Content '
          'Intent is on for this bot.',
        );
        if (tells) onSight?.call(hasText: false);
      }
      return null;
    }

    final text = _plain(content, mentions, botId, botRole);
    return MessageReceived(
      id: id,
      messageId: id,
      chat: await _chat(channelId, guildId, cancel),
      sender: _sender(
        author,
        data.object('member'),
        isWebhook: data.str('webhook_id') != null,
      ),
      at: _time(data.str('timestamp'), id),
      text: text.isEmpty ? stickers.join(' ') : text,
      forwarded: [
        // Discord does not say who wrote it first.
        for (final it in forwarded)
          ForwardedMessage(
            text: _plain(it.str('content') ?? '', mentions, botId, botRole),
          ),
      ],
      files: files,
      quoted: quoted,
      isForUs: guildId == null || isMentioned || (quoted?.isOurs ?? false),
    );
  }

  /// An application command (2) or a button (3) of an `INTERACTION_CREATE`.
  /// [commandNames] maps the names in the menu back to the commands.
  ChannelEvent? interaction(
    JsonMap data, {
    required Map<String, String> commandNames,
  }) {
    final id = data.str('id');
    final channelId = data.str('channel_id');
    final member = data.object('member');
    final user = member?.object('user') ?? data.object('user');
    final input = data.object('data');
    if (id == null || channelId == null || user == null || input == null) {
      return null;
    }
    final partial = data.object('channel');
    final chat = _chatOf(
      channelId,
      data.str('guild_id'),
      partial == null ? null : DiscordChannelInfo.fromJson(partial),
    );
    final sender = _sender(user, member);
    final at = _time(null, id);
    switch (data.integer('type')) {
      case 2:
        final name = input.str('name');
        if (name == null) return null;
        final arguments = [
          for (final option in input.objects('options'))
            if (option['value'] != null) '${option['value']}',
        ].join(' ').trim();
        return MessageReceived(
          id: id,
          messageId: 'interaction:$id',
          chat: chat,
          sender: sender,
          at: at,
          text: '/${commandNames[name] ?? name} $arguments'.trimRight(),
        );
      case 3:
        final value = input.str('custom_id');
        if (value == null) return null;
        return ButtonPressed(
          id: id,
          chat: chat,
          sender: sender,
          at: at,
          value: value,
          messageId: data.object('message')?.str('id'),
        );
      default:
        return null;
    }
  }

  Future<ChatRef> _chat(
    String channelId,
    String? guildId,
    CancelToken cancel,
  ) async => _chatOf(
    channelId,
    guildId,
    guildId == null ? null : await _directory.channel(channelId, cancel),
  );

  /// A thread is a conversation of its own inside its parent channel. Version 1
  /// knew neither servers nor threads.
  static ChatRef _chatOf(
    String channelId,
    String? guildId,
    DiscordChannelInfo? info,
  ) {
    final asPrivate = ChatRef(id: channelId, kind: ChatKind.direct);
    if (guildId == null) return asPrivate;
    final parent = info?.parentId;
    if (info != null && info.isThread && parent != null) {
      return ChatRef(
        id: parent,
        threadId: channelId,
        kind: ChatKind.group,
        title: info.name,
        formerly: [asPrivate],
      );
    }
    final name = info?.name;
    return ChatRef(
      id: channelId,
      kind: ChatKind.group,
      title: name == null ? null : '#$name',
      formerly: [asPrivate],
    );
  }

  static SenderRef _sender(
    JsonMap user,
    JsonMap? member, {
    bool isWebhook = false,
  }) => SenderRef(
    id: user.str('id') ?? '',
    name:
        member?.text('nick') ??
        user.text('global_name') ??
        user.str('username'),
    handle: user.str('username'),
    isBot: isWebhook || user.flag('bot'),
  );

  static QuotedMessage? _quoted(JsonMap? message, String botId) {
    final id = message?.str('id');
    if (message == null || id == null) return null;
    final author = message.object('author');
    return QuotedMessage(
      id: id,
      text: message.str('content') ?? '',
      authorName: author?.text('global_name') ?? author?.str('username'),
      isOurs: author?.str('id') == botId,
    );
  }

  /// Without the mentions of the bot, and with names instead of the ids of
  /// other people.
  static String _plain(
    String content,
    List<JsonMap> mentions,
    String botId,
    String? botRole,
  ) {
    var text = content.replaceAll(RegExp('<@!?${RegExp.escape(botId)}>'), '');
    if (botRole != null) text = text.replaceAll('<@&$botRole>', '');
    for (final user in mentions) {
      final id = user.str('id');
      final name = user.text('global_name') ?? user.str('username');
      if (id != null && name != null) {
        text = text.replaceAll('<@$id>', '@$name');
        text = text.replaceAll('<@!$id>', '@$name');
      }
    }
    return text.trim();
  }

  /// Snowflakes carry the milliseconds since 2015 in their upper bits.
  static DateTime _time(String? timestamp, String id) =>
      DateTime.tryParse(timestamp ?? '')?.toUtc() ??
      DateTime.fromMillisecondsSinceEpoch(
        ((int.tryParse(id) ?? 0) >> 22) + 1420070400000,
        isUtc: true,
      );
}
