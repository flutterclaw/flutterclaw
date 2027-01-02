import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import 'telegram_api.dart';
import 'telegram_content.dart';
import 'telegram_requests.dart';
import 'telegram_rich.dart';

final _log = Logger('fc.channels.telegram');

/// The bot that the token belongs to.
final class TelegramBot {
  const TelegramBot({required this.id, required this.usernames});

  final int id;

  /// In lowercase and without the `@`. A bot can have more than one.
  final Set<String> usernames;
}

/// Turns updates of the Bot API into channel events.
final class TelegramUpdates {
  TelegramUpdates({
    required this.bot,
    required this._api,
    required this._clock,
    required this._recall,
    required this._remember,
    required this._noteTopics,
    required List<CommandInfo> commands,
  }) : _commands = {
         for (final command in commands)
           for (final name in [command.name, ...command.aliases])
             menuName(name): name,
       };

  final TelegramBot bot;
  final TelegramApi _api;
  final Clock _clock;
  final String? Function(String key) _recall;
  final void Function(String key, String? value) _remember;

  /// Hears of each chat whether it has topics.
  final void Function(String chatId, {required bool has}) _noteTopics;

  /// From the spelling in the menu of Telegram to the name of the command.
  final Map<String, String> _commands;

  /// Albums in which one part addressed the bot. Only the part with the caption
  /// can mention it.
  final Set<String> _addressedAlbums = {};

  /// Telegram allows no hyphens in commands.
  static String menuName(String command) =>
      command.toLowerCase().replaceAll('-', '_');

  /// The events of a batch in order, with null where an update holds none.
  List<ChannelEvent?> parse(List<JsonMap> updates) {
    for (final update in updates) {
      final message = update.object('message');
      final album = message?.str('media_group_id');
      if (message != null && album != null && _addresses(message)) {
        if (_addressedAlbums.length >= 64) {
          _addressedAlbums.remove(_addressedAlbums.first);
        }
        _addressedAlbums.add(album);
      }
    }
    return [for (final update in updates) _read(update)];
  }

  /// An update that cannot be read is left out. It would come again and again,
  /// and nothing after it, if it stopped the receiving.
  ChannelEvent? _read(JsonMap update) {
    try {
      return _event(update);
    } on Object catch (error, stack) {
      _log.warning('An update could not be read', error.runtimeType, stack);
      return null;
    }
  }

  ChannelEvent? _event(JsonMap update) {
    final message = update.object('message');
    if (message != null) return _message(update, message);
    final edited = update.object('edited_message');
    if (edited != null) return _edit(update, edited);
    final callback = update.object('callback_query');
    if (callback != null) return _callback(callback);
    final reaction = update.object('message_reaction');
    if (reaction != null) return _reaction(update, reaction);
    final stopped = update.object('stopped_message_generation');
    if (stopped != null) return _stop(update, stopped);
    return null;
  }

  /// Telegram sends the whole message again, also when only a link in it got a
  /// preview. A live location comes with every step that somebody takes.
  ChannelEvent? _edit(JsonMap update, JsonMap message) {
    if (message.object('location') != null) return null;
    final now = _message(update, message);
    if (now == null || now.messageId == null || now.forwarded.isNotEmpty) {
      return null;
    }
    return MessageEdited(
      id: '${now.id}:u${update.integer('update_id')}',
      chat: now.chat,
      sender: now.sender,
      at: _date(message.integer('edit_date')),
      originalId: now.id,
      messageId: now.messageId,
      text: now.text,
      isForUs: now.isForUs,
    );
  }

  MessageReceived? _message(JsonMap update, JsonMap message) {
    final chat = message.object('chat');
    final chatId = chat?.integer('id');
    if (chat == null || chatId == null) return null;
    if (_noteMigration(chatId, message)) return null;
    final sender = _sender(message);
    if (sender == null) return null;
    final content = readContent(message, open: _open);
    final ref = _chat(chat, message);
    if (content == null) {
      if (ref.kind != ChatKind.direct || !isUnreadable(message)) return null;
      return MessageReceived(
        id: 'u${update.integer('update_id')}',
        chat: ref,
        sender: sender,
        at: _date(message.integer('date')),
        messageId: message.integer('message_id')?.toString(),
        isUnreadable: true,
      );
    }
    final forwarder = forwardedFrom(message.object('forward_origin'));
    final (text, mentioned) = _withoutMention(content);
    final command = forwarder == null
        ? _command(text)
        : (text: '', addressed: null);
    final quoted = _quoted(message);
    final album = message.str('media_group_id');
    final messageId = message.integer('message_id') ?? 0;
    final isForUs =
        ref.kind == ChatKind.direct ||
        !_isChannelPost(message) &&
            command.addressed != false &&
            (mentioned ||
                (quoted?.isOurs ?? false) ||
                command.addressed == true ||
                _addressedAlbums.contains(album));
    return MessageReceived(
      // Ephemeral messages all have the id 0.
      id: messageId == 0
          ? 'u${update.integer('update_id')}'
          : '$chatId:$messageId',
      chat: ref,
      sender: sender,
      at: _date(message.integer('date')),
      messageId: messageId == 0 ? null : '$messageId',
      text: command.text,
      forwarded: [
        if (forwarder != null)
          ForwardedMessage(text: content.text, authorName: forwarder),
      ],
      files: content.files,
      quoted: quoted,
      isForUs: isForUs,
    );
  }

  ChannelEvent? _callback(JsonMap callback) {
    final message = callback.object('message');
    final chat = message?.object('chat');
    final from = callback.object('from');
    final id = callback.str('id');
    final data = callback.str('data');
    if (from == null || id == null || data == null) return null;
    final user = _user(from);
    if (user == null) return null;
    // In a topic of a private chat the message can be missing. The chat is the
    // user there, and which topic it was remains unknown.
    final isBare = message == null && callback.str('inline_message_id') == null;
    if (!isBare && chat?.integer('id') == null) return null;
    return ButtonPressed(
      id: 'cb:$id',
      chat: isBare
          ? ChatRef(id: _knownAs(from.integer('id')!), kind: ChatKind.direct)
          : _chat(chat!, message!),
      sender: user,
      at: _clock.now(),
      value: data,
      messageId: message?.integer('message_id')?.toString(),
    );
  }

  /// Telegram reports the reactions to all messages, and the topic of none.
  ChannelEvent? _reaction(JsonMap update, JsonMap reaction) {
    final chat = reaction.object('chat');
    final from = reaction.object('user');
    final messageId = reaction.integer('message_id');
    Set<String> emojiIn(String key) => {
      for (final one in reaction.objects(key)) ?one.str('emoji'),
    };
    final added = emojiIn('new_reaction').difference(emojiIn('old_reaction'));
    // Nobody is named who reacts for a whole channel.
    final user = from == null ? null : _user(from);
    if (chat?.integer('id') == null ||
        user == null ||
        messageId == null ||
        added.isEmpty) {
      return null;
    }
    return ReactionGiven(
      id: 'reaction:${update.integer('update_id')}',
      chat: _chat(chat!, reaction),
      sender: user,
      at: _date(reaction.integer('date')),
      messageId: '$messageId',
      emoji: added.last,
    );
  }

  ChannelEvent? _stop(JsonMap update, JsonMap stopped) {
    final chat = stopped.object('chat');
    final id = chat?.integer('id');
    // Drafts exist only in private chats, where the chat is the user.
    if (chat == null || id == null || chat.str('type') != 'private') {
      return null;
    }
    return StopRequested(
      id: 'stop:${update.integer('update_id')}',
      chat: ChatRef(
        id: _knownAs(id),
        kind: ChatKind.direct,
        threadId: stopped.integer('message_thread_id')?.toString(),
        title: _fullName(chat),
      ),
      sender: SenderRef(
        id: '$id',
        name: _fullName(chat),
        handle: chat.str('username'),
      ),
      at: _clock.now(),
    );
  }

  /// A group that becomes a supergroup gets a new id. The old one stays the id
  /// of the chat, so that its session and the rules of the owner survive; the
  /// Bot API names the new one when something is sent to the old one.
  bool _noteMigration(int chatId, JsonMap message) {
    final to = message.integer('migrate_to_chat_id');
    final from = message.integer('migrate_from_chat_id');
    if (to != null) _remember('chat.$to', _knownAs(chatId));
    if (from != null) _remember('chat.$chatId', _knownAs(from));
    return to != null || from != null;
  }

  String _knownAs(int chatId) => _recall('chat.$chatId') ?? '$chatId';

  ChatRef _chat(JsonMap chat, JsonMap message) {
    final isPrivate = chat.str('type') == 'private';
    final topic = message.flag('is_topic_message')
        ? message.integer('message_thread_id')
        : null;
    final id = _knownAs(chat.integer('id')!);
    final hasTopics = chat.flag('is_forum');
    _noteTopics(id, has: hasTopics);
    return ChatRef(
      id: id,
      kind: isPrivate ? ChatKind.direct : ChatKind.group,
      // Messages of the General topic name none. What was said in the group
      // before it had topics is there too, so it is the group itself.
      threadId: topic?.toString(),
      title: chat.str('title') ?? _fullName(chat),
      formerly: [
        if (hasTopics && topic == null)
          ChatRef(id: id, kind: ChatKind.group, threadId: generalTopic),
      ],
    );
  }

  /// Anonymous administrators and channels write as a chat; the user Telegram
  /// puts in `from` then is a placeholder that everybody shares.
  SenderRef? _sender(JsonMap message) {
    final chat = message.object('sender_chat');
    final id = chat?.integer('id');
    if (chat != null && id != null) {
      return SenderRef(
        id: '$id',
        name: chat.str('title'),
        handle: chat.str('username'),
      );
    }
    final from = message.object('from');
    return from == null ? null : _user(from);
  }

  SenderRef? _user(JsonMap user) {
    final id = user.integer('id');
    if (id == null) return null;
    return SenderRef(
      id: '$id',
      name: _fullName(user),
      handle: user.str('username'),
      isBot: user.flag('is_bot'),
    );
  }

  bool _isChannelPost(JsonMap message) => message.flag('is_automatic_forward');

  bool _addresses(JsonMap message) {
    final content = readContent(message, open: _open);
    if (content == null) return false;
    final (text, mentioned) = _withoutMention(content);
    return mentioned ||
        _command(text).addressed == true ||
        (_quoted(message)?.isOurs ?? false);
  }

  /// The text without the mentions of this bot, and whether there was one.
  (String, bool) _withoutMention(TelegramContent content) {
    var text = content.text;
    var mentioned = false;
    // From the end, so that the offsets before stay right.
    final entities = [...content.entities]
      ..sort((a, b) => (b.integer('offset') ?? 0) - (a.integer('offset') ?? 0));
    for (final entity in entities) {
      final start = entity.integer('offset') ?? -1;
      final end = start + (entity.integer('length') ?? 0);
      if (start < 0 || end > text.length || end <= start) continue;
      final ours = switch (entity.str('type')) {
        'mention' => bot.usernames.contains(
          text.substring(start + 1, end).toLowerCase(),
        ),
        'text_mention' => entity.object('user')?.integer('id') == bot.id,
        _ => false,
      };
      if (!ours) continue;
      mentioned = true;
      var before = text.substring(0, start);
      var after = text.substring(end);
      if (before.trim().isEmpty) {
        after = after.replaceFirst(RegExp(r'^[ \t,:]+'), '');
      } else if (before.endsWith(' ') && after.startsWith(' ')) {
        after = after.substring(1);
      }
      if (after.isEmpty) before = before.trimRight();
      text = '$before$after';
    }
    return (text, mentioned);
  }

  /// Reads a command at the start of [text]. `addressed` is true for one that
  /// is meant for this bot, false for one meant for another, null otherwise.
  ({String text, bool? addressed}) _command(String text) {
    final match = RegExp(r'^/([A-Za-z0-9_]+)(@[A-Za-z0-9_]+)?(?=\s|$)')
        .firstMatch(text);
    if (match == null) return (text: text, addressed: null);
    final target = match[2]?.substring(1).toLowerCase();
    if (target != null && !bot.usernames.contains(target)) {
      return (text: text, addressed: false);
    }
    final known = _commands[match[1]!.toLowerCase()];
    return (
      text: '/${known ?? match[1]}${text.substring(match.end)}',
      // In a group with one bot the menu inserts the command alone.
      addressed: target != null || known != null ? true : null,
    );
  }

  QuotedMessage? _quoted(JsonMap message) {
    final selected = pickedWords(message.object('quote'));
    final external = message.object('external_reply');
    if (external != null) {
      // A message of another chat. Of its words only the selected ones come,
      // and its id means nothing here.
      final origin = external.object('origin');
      final content = readContent(external, open: _open);
      return QuotedMessage(
        id:
            '${external.object('chat')?.integer('id') ?? ''}:'
            '${external.integer('message_id') ?? ''}',
        text: selected ?? content?.text ?? '',
        files: content?.files ?? const [],
        authorName: forwardedFrom(origin),
        isOurs: origin?.object('sender_user')?.integer('id') == bot.id,
      );
    }
    final replied = message.object('reply_to_message');
    final id = replied?.integer('message_id');
    if (replied == null || id == null) return null;
    // Every message of a topic "replies" to the one that created the topic.
    if (replied['forum_topic_created'] != null &&
        id == message.integer('message_thread_id')) {
      return null;
    }
    final from = replied.object('from');
    final author = from?.integer('id');
    final sender = replied.object('sender_chat');
    final content = readContent(replied, open: _open);
    return QuotedMessage(
      id: '$id',
      text: selected ?? content?.text ?? '',
      files: content?.files ?? const [],
      authorName: sender?.str('title') ?? _fullName(from ?? const {}),
      isOurs: author == bot.id,
      isBySender:
          author != null &&
          author != bot.id &&
          author == message.object('from')?.integer('id') &&
          sender == null &&
          message['sender_chat'] == null &&
          replied['forward_origin'] == null,
    );
  }

  Stream<List<int>> _open(String fileId, CancelToken cancel) async* {
    final reply = await _api.call(
      'getFile',
      params: {'file_id': fileId},
      cancel: cancel,
    );
    switch (reply) {
      case TelegramOk(:final object):
        final path = object.str('file_path');
        if (path == null) {
          throw const ServiceUnreachable(
            'Telegram did not say where the file is',
            mayHaveArrived: true,
            isLasting: true,
          );
        }
        yield* _api.download(path, cancel: cancel);
      case final TelegramError error:
        if (error.saysAny(const ['file is too big'])) throw telegramFileLimit;
        throw ServiceUnreachable(
          'Telegram did not give the file: ${error.description}',
          mayHaveArrived: true,
          isLasting: error.status < 500,
        );
    }
  }

  DateTime _date(int? seconds) => seconds == null || seconds == 0
      ? _clock.now()
      : dateTimeFromEpochSeconds(seconds);
}

String? _fullName(JsonMap who) {
  final name = [?who.text('first_name'), ?who.text('last_name')].join(' ');
  return name.isEmpty ? null : name;
}
