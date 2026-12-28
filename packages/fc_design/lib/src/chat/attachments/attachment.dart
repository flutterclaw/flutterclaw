import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';
import 'sound.dart';

enum FcAttachmentKind {
  image(FcIcon.image),
  video(FcIcon.video),
  audio(FcIcon.audio),
  document(FcIcon.document),
  code(FcIcon.code),
  table(FcIcon.table),

  /// A long text that was pasted.
  text(FcIcon.paste),
  location(FcIcon.location),
  contact(FcIcon.contacts),
  event(FcIcon.calendar);

  const FcAttachmentKind(this.icon);

  final FcIcon icon;
}

/// Something that goes with a message or that the agent has made.
@immutable
final class FcAttachment {
  const FcAttachment({
    required this.id,
    required this.name,
    this.kind = FcAttachmentKind.document,
    this.image,
    this.size,
    this.detail,
    this.progress,
    this.failure,
    this.sound,
  });

  final String id;

  /// The name of the file, or what is in the picture.
  final String name;
  final FcAttachmentKind kind;

  /// The picture itself, or a preview of something else.
  final ImageProvider? image;

  /// Of [image] in pixels. Known sizes keep the conversation still while pictures
  /// load.
  final Size? size;

  /// "84 KB", "0:42", "12 lines".
  final String? detail;

  /// How much has been uploaded, from 0 to 1. Null when there is nothing to wait
  /// for.
  final double? progress;

  /// Why it cannot be sent, in one sentence.
  final String? failure;

  /// Plays it in place. Null for anything but a recording.
  final FcSound? sound;

  bool get isPicture => kind == FcAttachmentKind.image && image != null;
}
