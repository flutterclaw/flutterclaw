import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_event.dart';
import '../adapter/service_client.dart';
import 'signal_api.dart';
import 'signal_memory.dart';

/// The id under which signal-cli-rest-api takes messages for a group.
String signalGroupChat(String groupId) =>
    'group.${base64.encode(utf8.encode(groupId))}';

/// Turns what signal-cli reports into channel events.
final class SignalEnvelopes {
  SignalEnvelopes({
    required this._api,
    required this._memory,
    required List<CommandInfo> commands,
  }) : _commands = {
         for (final command in commands)
           for (final name in [command.name, ...command.aliases])
             name.toLowerCase(),
       };

  final SignalApi _api;
  final SignalMemory _memory;
  final Set<String> _commands;

  String get _number => _api.number;

  bool _isSelf(String? id) =>
      id != null && (id == _number || id == _memory.uuid);

  /// The event in [received], an object with an `envelope`, or null for
  /// receipts, typing, stories and everything else that is not a
  /// message for the agent.
  ChannelEvent? parse(JsonMap received) {
    final account = received.str('account');
    final envelope = received.object('envelope');
    if (envelope == null || account != null && account != _number) return null;
    final number = envelope.text('sourceNumber');
    final uuid = envelope.text('sourceUuid');
    final source = uuid ?? number ?? envelope.text('source');
    if (source == null) return null;

    final sync = envelope.object('syncMessage');
    if (sync != null) {
      // A sync message comes from another device of this account.
      if (uuid != null) _memory.uuid = uuid;
      final sent = sync.object('sentMessage');
      return sent == null ? null : _noteToSelf(envelope, sent, source);
    }
    // Edits are left out: the message was answered already.
    final data = envelope.object('dataMessage');
    if (data == null || _isSelf(number) || _isSelf(uuid)) return null;
    return _message(
      envelope,
      data,
      author: source,
      sender: SenderRef(
        id: source,
        name: envelope.text('sourceName'),
        aliases: {?number, ?uuid}..remove(source),
      ),
    );
  }

  /// What the owner writes to themselves on another device, which is how the
  /// agent is used when the number is their own. Messages they send to others
  /// are none of the agent's business.
  ChannelEvent? _noteToSelf(JsonMap envelope, JsonMap sent, String source) {
    final to = [
      sent.text('destinationNumber'),
      sent.text('destinationUuid'),
      sent.text('destination'),
    ];
    if (sent['groupInfo'] != null || !to.any(_isSelf)) return null;
    final timestamp = sent.integer('timestamp');
    if (timestamp != null && _memory.wasSent(timestamp)) return null;
    // The number is the id of the account, which the core takes for an echo of
    // the agent's own messages.
    final id = source == _number ? 'self' : source;
    return _message(
      envelope,
      sent,
      author: source,
      sender: SenderRef(
        id: id,
        name: envelope.text('sourceName'),
        aliases: {_number},
      ),
    );
  }

  /// [author] is who wrote it on Signal, which is also the id of the direct
  /// chat.
  ChannelEvent? _message(
    JsonMap envelope,
    JsonMap data, {
    required String author,
    required SenderRef sender,
  }) {
    // Deletions and group updates hold no message.
    if (data['remoteDelete'] != null) return null;
    final timestamp =
        data.integer('timestamp') ?? envelope.integer('timestamp');
    if (timestamp == null) return null;
    if (data['reaction'] != null) {
      return _reaction(data, timestamp, author: author, sender: sender);
    }
    final group = data.object('groupInfo');
    final groupId = group?.text('groupId');

    final (text, mentioned) = _text(data);
    final viewOnce = data.flag('viewOnce');
    final files = viewOnce ? const <IncomingFile>[] : _files(data);
    final shown = viewOnce ? '[View-once message]' : text;
    if (shown.trim().isEmpty && files.isEmpty) return null;
    final chatId = groupId != null ? signalGroupChat(groupId) : author;
    _memory
      ..noteText(timestamp, shown)
      ..noteFiles(chatId, timestamp, files);

    final quoted = _quoted(
      data.object('quote'),
      chatId: chatId,
      senderIds: {author, ...sender.aliases},
      isGroup: groupId != null,
    );
    final command = RegExp(r'^/([A-Za-z0-9_-]+)').firstMatch(shown)?[1];
    return MessageReceived(
      id: '${sender.id}:$timestamp',
      chat: ChatRef(
        id: chatId,
        kind: groupId != null ? ChatKind.group : ChatKind.direct,
        title: groupId != null
            ? group?.text('groupName') ?? group?.text('name')
            : sender.name,
        formerly: [
          // Version 1 went by `source`, which is the number where that is known.
          if (groupId == null)
            for (final id in {
              ?envelope.text('source'),
              ?envelope.text('sourceNumber'),
            })
              if (id != author) ChatRef(id: id, kind: ChatKind.direct),
        ],
      ),
      sender: sender,
      at: DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true),
      // Quoting needs the time and the author.
      messageId: '$timestamp:$author',
      text: shown,
      files: files,
      quoted: quoted,
      isForUs:
          groupId == null ||
          mentioned ||
          (quoted?.isOurs ?? false) ||
          _commands.contains(command?.toLowerCase()),
    );
  }

  /// Null for a reaction that is taken back, or to something the agent did not
  /// write.
  ChannelEvent? _reaction(
    JsonMap data,
    int timestamp, {
    required String author,
    required SenderRef sender,
  }) {
    final reaction = data.object('reaction');
    final emoji = reaction?.text('emoji');
    final target = reaction?.integer('targetSentTimestamp');
    final isOnOurs = [
      reaction?.text('targetAuthorUuid'),
      reaction?.text('targetAuthorNumber'),
      reaction?.text('targetAuthor'),
    ].any(_isSelf);
    if (emoji == null ||
        target == null ||
        !isOnOurs ||
        reaction!.flag('isRemove')) {
      return null;
    }
    final groupId = data.object('groupInfo')?.text('groupId');
    return ReactionGiven(
      id: '${sender.id}:$timestamp',
      chat: ChatRef(
        id: groupId == null ? author : signalGroupChat(groupId),
        kind: groupId == null ? ChatKind.direct : ChatKind.group,
      ),
      sender: sender,
      at: DateTime.fromMillisecondsSinceEpoch(timestamp, isUtc: true),
      messageId: '$target',
      emoji: emoji,
    );
  }

  /// The text with mentions written out and without the ones of this account,
  /// and whether there was one.
  (String, bool) _text(JsonMap data) {
    var text = data.str('message') ?? '';
    var mentioned = false;
    final mentions = data.objects('mentions')
      ..sort((a, b) => (b.integer('start') ?? 0) - (a.integer('start') ?? 0));
    for (final mention in mentions) {
      final start = mention.integer('start') ?? -1;
      final end = start + (mention.integer('length') ?? 1);
      if (start < 0 || end > text.length || end <= start) continue;
      final number = mention.text('number');
      final uuid = mention.text('uuid');
      if (number == _number && uuid != null) _memory.uuid = uuid;
      final ours = _isSelf(number) || _isSelf(uuid);
      mentioned = mentioned || ours;
      var before = text.substring(0, start);
      var after = text.substring(end);
      var name = '';
      if (!ours) {
        name = '@${mention.text('name') ?? number ?? uuid ?? 'someone'}';
      } else if (before.trim().isEmpty) {
        after = after.replaceFirst(RegExp(r'^[ \t,:]+'), '');
      } else if (before.endsWith(' ') && after.startsWith(' ')) {
        after = after.substring(1);
      }
      if (ours && after.isEmpty) before = before.trimRight();
      text = '$before$name$after';
    }
    final sticker = data.object('sticker');
    if (text.isEmpty && sticker != null) {
      text = sticker.text('emoji') ?? '[Sticker]';
    }
    for (final contact in data.objects('contacts')) {
      final name = contact.object('name');
      final phones = [
        for (final phone in contact.objects('phone')) ?phone.text('value'),
      ];
      final who = [
        ?name?.text('given') ?? name?.text('nickname'),
        ?name?.text('family'),
        ...phones,
      ];
      text = '$text\n[Contact: ${who.join(' ')}]'.trim();
    }
    return (text, mentioned);
  }

  List<IncomingFile> _files(JsonMap data) => [
    for (final attachment in data.objects('attachments'))
      if (attachment.text('id') case final id?) _file(id, attachment),
  ];

  IncomingFile _file(String id, JsonMap attachment) {
    final type = attachment.text('contentType') ?? 'application/octet-stream';
    final name = attachment.text('filename');
    return IncomingFile(
      name: name ?? 'attachment.${type.split('/').last.split(';').first}',
      mimeType: type,
      bytes: attachment.integer('size'),
      // Older versions do not say; a recording has no file name.
      isVoiceNote:
          attachment.boolean('isVoiceNote') ??
          (type.startsWith('audio/') && name == null),
      open: (cancel) => _api.attachment(id, cancel: cancel),
    );
  }

  /// What [quote] repeats comes from the device that sends it.
  QuotedMessage? _quoted(
    JsonMap? quote, {
    required String chatId,
    required Set<String> senderIds,
    required bool isGroup,
  }) {
    final id = quote?.integer('id');
    if (quote == null || id == null) return null;
    final author =
        quote.text('authorUuid') ??
        quote.text('authorNumber') ??
        quote.text('author');
    final ours =
        _memory.wasSent(id) ||
        // In a note to self the owner and the agent share the account.
        isGroup && (_isSelf(author) || _isSelf(quote.text('authorNumber')));
    return QuotedMessage(
      id: '$id:${author ?? ''}',
      text: quote.str('text') ?? '',
      files:
          _memory.filesOf(chatId, id) ??
          [for (final it in quote.objects('attachments')) _named(it)],
      isOurs: ours,
      isBySender:
          !ours &&
          (senderIds.contains(author) ||
              senderIds.contains(quote.text('authorNumber'))),
    );
  }

  /// A file of a message that was not seen here. The server has only a small
  /// preview of it.
  static IncomingFile _named(JsonMap attachment) => IncomingFile(
    name: attachment.text('filename') ?? 'file',
    mimeType: attachment.text('contentType') ?? 'application/octet-stream',
    open: (_) => Stream.error(
      const ServiceUnreachable(
        'Signal does not give the files of older messages',
        mayHaveArrived: true,
        isLasting: true,
      ),
    ),
  );
}
