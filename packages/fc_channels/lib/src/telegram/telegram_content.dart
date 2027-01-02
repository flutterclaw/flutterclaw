import 'package:fc_core/fc_core.dart';

import '../adapter/channel_event.dart';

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

/// The text and files of [message], or null when it holds neither, as service
/// messages do.
TelegramContent? readContent(
  JsonMap message, {
  required TelegramFileOpener open,
}) {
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
  final files = [
    ?file(largest, 'photo.jpg', 'image/jpeg'),
    ?file(animation, 'animation.mp4', 'video/mp4'),
    if (animation == null)
      ?file(message.object('document'), 'file', 'application/octet-stream'),
    ?file(message.object('voice'), 'voice.ogg', 'audio/ogg', isVoiceNote: true),
    ?file(message.object('audio'), 'audio.mp3', 'audio/mpeg'),
    ?file(message.object('video'), 'video.mp4', 'video/mp4'),
    ?file(message.object('video_note'), 'video_note.mp4', 'video/mp4'),
  ];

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
  final rich = message.object('rich_message');
  if (rich != null) {
    final text = [for (final block in rich.list('blocks')) _plain(block)]
        .where((line) => line.isNotEmpty)
        .join('\n');
    return text.isEmpty ? null : text;
  }
  return null;
}

/// The words of a block of a rich message.
String _plain(Object? node, [int depth = 0]) {
  if (depth > 32) return '';
  if (node is String) return node;
  if (node is List<Object?>) {
    return [for (final item in node) _plain(item, depth + 1)].join();
  }
  final map = asJsonMap(node);
  if (map == null) return '';
  return [
    for (final key in const ['summary', 'text', 'blocks', 'items', 'cells'])
      if (map[key] != null) _plain(map[key], depth + 1),
  ].join(' ');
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
