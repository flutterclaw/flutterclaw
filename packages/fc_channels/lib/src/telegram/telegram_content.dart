import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';
import 'telegram_rich.dart';

/// A bot can send more than it can read.
const FileTooLarge telegramFileLimit = FileTooLarge(
  20 << 20,
  'larger than the 20 MB that Telegram gives to agents',
);

/// Opens the file with a `file_id`.
typedef TelegramFileOpener = Stream<List<int>> Function(
  String fileId,
  CancelToken cancel,
);

/// What a message holds. [entities] refer to [text] in UTF-16 code units.
final class TelegramContent {
  const TelegramContent(
    this.text, {
    this.entities = const [],
    this.files = const [],
  });

  final String text;
  final List<JsonMap> entities;
  final List<IncomingFile> files;
}

List<IncomingFile> _filesOf(JsonMap message, TelegramFileOpener open) {
  IncomingFile? file(
    JsonMap? source,
    String name,
    String mimeType, {
    bool isVoiceNote = false,
  }) {
    final id = source?.str('file_id');
    if (source == null || id == null) return null;
    return IncomingFile(
      name: source.text('file_name') ?? name,
      mimeType: source.text('mime_type') ?? mimeType,
      bytes: source.integer('file_size'),
      isVoiceNote: isVoiceNote,
      limit: telegramFileLimit,
      open: (cancel) => open(id, cancel),
    );
  }

  final sizes = message.objects('photo');
  JsonMap? largest;
  for (final size in sizes) {
    int area(JsonMap? photo) =>
        (photo?.integer('width') ?? 0) * (photo?.integer('height') ?? 0);
    if (largest == null || area(size) >= area(largest)) largest = size;
  }
  // An animation also comes as a document, for old clients.
  final animation = message.object('animation');
  return [
    ?file(largest, 'photo.jpg', 'image/jpeg'),
    ?file(animation, 'animation.mp4', 'video/mp4'),
    if (animation == null)
      ?file(message.object('document'), 'file', 'application/octet-stream'),
    ?file(
      // The second is its name inside of a rich message.
      message.object('voice') ?? message.object('voice_note'),
      'voice.ogg',
      'audio/ogg',
      isVoiceNote: true,
    ),
    ?file(message.object('audio'), 'audio.mp3', 'audio/mpeg'),
    ?file(message.object('video'), 'video.mp4', 'video/mp4'),
    ?file(message.object('video_note'), 'video_note.mp4', 'video/mp4'),
  ];
}

/// As many as an album has. The sender decides how many a rich message names.
const int _maxRichFiles = 10;

/// The text and files of [message], or null when it holds neither, as service
/// messages do.
TelegramContent? readContent(
  JsonMap message, {
  required TelegramFileOpener open,
}) {
  final rich = switch (message.object('rich_message')) {
    final blocks? => TelegramRich.read(blocks),
    null => null,
  };
  final ownFiles = _filesOf(message, open);
  final files = ownFiles.isNotEmpty || rich == null
      ? ownFiles
      : rich.holders
            .expand((holder) => _filesOf(holder, open))
            .take(_maxRichFiles)
            .toList();

  // Where the blocks are, the plain fields are missing or empty.
  if (rich != null &&
      rich.text.isNotEmpty &&
      message.text('text') == null &&
      message.text('caption') == null) {
    return TelegramContent(rich.text, entities: rich.mentions, files: files);
  }
  final written = message.str('text');
  final caption = message.str('caption');
  if (written != null) {
    return TelegramContent(
      written,
      entities: message.objects('entities'),
      files: files,
    );
  }
  if (caption != null) {
    return TelegramContent(
      caption,
      entities: message.objects('caption_entities'),
      files: files,
    );
  }
  final described = _described(message);
  if (described != null) return TelegramContent(described, files: files);
  return files.isEmpty ? null : TelegramContent('', files: files);
}

/// Whether somebody sent [message], though [readContent] finds nothing in it. By
/// name, because Telegram also puts into messages what happens in a chat, and
/// adds new kinds of that.
bool isUnreadable(JsonMap message) => const {
  'rich_message',
  'story',
  'paid_media',
  'checklist',
  'game',
  'invoice',
  'giveaway',
}.any(message.containsKey);

/// Content that is not a file, as text.
String? _described(JsonMap message) {
  final sticker = message.object('sticker');
  if (sticker != null) return sticker.str('emoji') ?? '[Sticker]';
  final venue = message.object('venue');
  final location =
      venue?.object('location') ?? message.object('location') ?? const {};
  final latitude = location.number('latitude');
  final longitude = location.number('longitude');
  if (latitude != null && longitude != null) {
    if (venue == null) return '[Location: $latitude, $longitude]';
    final name = [?venue.text('title'), ?venue.text('address')].join(', ');
    return '[Place: $name ($latitude, $longitude)]';
  }
  final contact = message.object('contact');
  if (contact != null) {
    final parts = [
      ?contact.text('first_name'),
      ?contact.text('last_name'),
      ?contact.text('phone_number'),
    ];
    return '[Contact: ${parts.join(' ')}]';
  }
  final poll = message.object('poll');
  if (poll != null) {
    return [
      '[Poll: ${poll.str('question') ?? ''}]',
      for (final option in poll.objects('options'))
        '- ${option.str('text') ?? ''}',
    ].join('\n');
  }
  final dice = message.object('dice');
  if (dice != null) {
    return '[Dice ${dice.str('emoji') ?? ''}: ${dice.integer('value')}]';
  }
  return null;
}

/// Who wrote a forwarded message first, or null when it is not one.
String? forwardedFrom(JsonMap? origin) {
  if (origin == null) return null;
  final user = origin.object('sender_user');
  final chat = origin.object('sender_chat') ?? origin.object('chat');
  final name = [?user?.text('first_name'), ?user?.text('last_name')].join(' ');
  return name.isNotEmpty
      ? name
      : origin.text('sender_user_name') ?? chat?.text('title') ?? 'somebody';
}
