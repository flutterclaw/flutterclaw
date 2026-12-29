import '../api/messages.dart';
import '../proto/message.dart';
import '../proto/message_media.dart';
import '../proto/message_parts.dart';
import '../proto/message_plan_parts.dart';

/// What [message] says, or a line in brackets for what is no text. Empty when it
/// says nothing to a person: a reaction, a vote, or something between devices.
String wordsOf(Message message) {
  final content = message.content;
  if (content.text ?? content.extendedText?.text case final text?) return text;
  if (content.choice case final choice?) return choice;
  if (content.media case final media?) return _mediaWords(media);
  if (content.location case final location?) return _placeWords(location);
  if (content.contact case final contact?) return _contactWords(contact);
  if (content.contacts case final list?) {
    return list.contacts.map(_contactWords).join('\n');
  }
  if (content.poll case final poll?) {
    return [
      '[Poll: ${poll.question ?? ''}]',
      for (final option in poll.options) '- $option',
    ].join('\n');
  }
  if (content.invite case final invite?) return _inviteWords(invite);
  if (content.event case final event?) return _eventWords(event);
  return '';
}

/// The file in [message], or null when there is none that can be fetched.
WaFile? fileIn(Message message) {
  final media = message.content.media;
  if (media == null) return null;
  final MediaMessage(:key, :hash, :encryptedHash, :path) = media;
  if (path == null ||
      key?.length != 32 ||
      hash?.length != 32 ||
      encryptedHash?.length != 32) {
    return null;
  }
  return WaFile(
    kind: switch (media.kind) {
      MediaKind.image => WaFileKind.image,
      MediaKind.video => WaFileKind.video,
      MediaKind.sticker => WaFileKind.sticker,
      MediaKind.document => WaFileKind.document,
      MediaKind.audio =>
        media.isVoice ?? false ? WaFileKind.voice : WaFileKind.audio,
    },
    mimeType: media.mimeType ?? 'application/octet-stream',
    key: key!,
    path: path,
    url: media.url,
    hash: hash!,
    encryptedHash: encryptedHash!,
    name: media.name ?? media.title,
    bytes: switch (media.size) {
      final size? when size >= 0 => size,
      _ => null,
    },
    seconds: media.seconds,
  );
}

String _mediaWords(MediaMessage media) {
  if (media.kind == MediaKind.sticker) return '[Sticker]';
  return media.caption ?? '';
}

String _placeWords(LocationPart place) {
  final at = '${place.latitude}, ${place.longitude}';
  final name = [
    ?place.name,
    ?place.address,
  ].where((part) => part.isNotEmpty).join(', ');
  final line = place.isLive
      ? '[Live location: $at]'
      : name.isEmpty
      ? '[Location: $at]'
      : '[Place: $name ($at)]';
  return [line, ?place.caption].where((part) => part.isNotEmpty).join('\n');
}

String _contactWords(ContactPart contact) {
  final numbers = _number
      .allMatches(contact.vcard ?? '')
      .take(4)
      .map((match) => match[1]!.trim());
  final parts = [?contact.name, ...numbers].where((part) => part.isNotEmpty);
  return '[Contact: ${parts.join(' ')}]';
}

final RegExp _number = RegExp(
  r'^(?:item\d+\.)?TEL[^:\r\n]*:([^\r\n]{1,40})',
  multiLine: true,
  caseSensitive: false,
);

String _inviteWords(GroupInvitePart invite) => [
  '[Invitation to the group ${invite.groupName ?? ''}]',
  ?invite.caption,
].join('\n');

String _eventWords(EventPart event) {
  final start = event.startsAt;
  final place = event.location;
  return [
    '[${event.isCanceled ?? false ? 'Canceled event' : 'Event'}: '
        '${event.name ?? ''}]',
    if (start != null && start > 0 && start < 1 << 33)
      DateTime.fromMillisecondsSinceEpoch(
        start * 1000,
        isUtc: true,
      ).toIso8601String(),
    if (place != null) _placeWords(place),
    ?event.description,
    ?event.joinLink,
  ].where((line) => line.isNotEmpty).join('\n');
}
