import 'package:meta/meta.dart';

/// One piece of a message.
@immutable
sealed class ContentPart {
  const ContentPart();
}

final class TextPart extends ContentPart {
  const TextPart(this.text);

  final String text;

  @override
  bool operator ==(Object other) => other is TextPart && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// An image, sound, video or document kept in a file.
///
/// History holds references, never base64: the bytes are read and encoded only
/// while a request body is being built.
final class MediaPart extends ContentPart {
  const MediaPart({
    required this.mimeType,
    required this.blob,
    this.name,
    this.isVoiceNote = false,
    this.transcript,
    this.refusal,
    this.modelCopy,
  });

  final String mimeType;
  final BlobRef blob;

  /// File name to show to the user and to the model.
  final String? name;

  /// Whether the author of the message spoke it, rather than attached it.
  final bool isVoiceNote;

  /// What is said in a recording, once it was written down. Empty when nobody
  /// speaks.
  final String? transcript;

  /// What the model reads in place of the file, once its provider has refused
  /// it. Such a file is not sent again.
  final String? refusal;

  /// A JPEG that models get in place of a picture that is large or in a format
  /// few of them read. People and tools keep the file itself.
  final BlobRef? modelCopy;

  /// This file as a request has it.
  MediaPart get forModel => switch (modelCopy) {
    null => this,
    final copy => MediaPart(mimeType: 'image/jpeg', blob: copy, name: name),
  };

  MediaPart withTranscript(String text) => MediaPart(
    mimeType: mimeType,
    blob: blob,
    name: name,
    isVoiceNote: isVoiceNote,
    transcript: text,
    refusal: refusal,
    modelCopy: modelCopy,
  );

  MediaPart withRefusal(String note) => MediaPart(
    mimeType: mimeType,
    blob: blob,
    name: name,
    isVoiceNote: isVoiceNote,
    transcript: transcript,
    refusal: note,
    modelCopy: modelCopy,
  );

  MediaPart withModelCopy(BlobRef copy) => MediaPart(
    mimeType: mimeType,
    blob: blob,
    name: name,
    isVoiceNote: isVoiceNote,
    transcript: transcript,
    refusal: refusal,
    modelCopy: copy,
  );

  bool get isImage => mimeType.startsWith('image/');
  bool get isAudio => mimeType.startsWith('audio/');
  bool get isPdf => mimeType == 'application/pdf';

  /// The name `ModelInfo.inputs` has for files like this one: `image`, `audio`,
  /// `video`, `pdf`, or something no model takes.
  String get kind => isPdf ? 'pdf' : mimeType.split('/').first;
}

/// The model asks to run a tool.
final class ToolCallPart extends ContentPart {
  const ToolCallPart({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;

  /// Exactly the text the model produced, so replaying it keeps prompt caches
  /// valid. It may be malformed; the turn engine validates it.
  final String argumentsJson;
}

/// What a tool returned.
final class ToolResultPart extends ContentPart {
  const ToolResultPart({
    required this.callId,
    required this.toolName,
    required this.parts,
    this.isError = false,
  });

  final String callId;
  final String toolName;

  /// Text and media only.
  final List<ContentPart> parts;
  final bool isError;
}

/// Reference to an immutable file, addressed by its content.
@immutable
final class BlobRef {
  const BlobRef({
    required this.path,
    required this.sha256,
    required this.bytes,
  });

  /// Absolute path on this device.
  final String path;
  final String sha256;
  final int bytes;
}

enum LlmRole { user, assistant, tool }

/// State a provider wants back unchanged with the history: thinking blocks and
/// their signatures, encrypted reasoning items, thought signatures.
///
/// It is valid only for the provider host and model that produced it. A
/// transport ignores state it does not own, which is what makes switching
/// models in the middle of a conversation safe.
@immutable
final class ReplayState {
  const ReplayState({
    required this.format,
    required this.host,
    required this.model,
    required this.items,
  });

  /// Name of the wire format, for example `anthropic_messages`.
  final String format;
  final String host;
  final String model;

  /// Never edited and never reordered.
  final List<Map<String, Object?>> items;

  Map<String, Object?> toJson() => {
    'format': format,
    'host': host,
    'model': model,
    'items': items,
  };
}

@immutable
final class LlmMessage {
  const LlmMessage(this.role, this.parts, {this.replay});

  LlmMessage.user(String text) : this(LlmRole.user, [TextPart(text)]);

  LlmMessage.assistant(String text) : this(LlmRole.assistant, [TextPart(text)]);

  final LlmRole role;
  final List<ContentPart> parts;

  /// Only on assistant messages.
  final ReplayState? replay;

  /// The text parts joined, without tool calls or media.
  String get text => [
    for (final part in parts)
      if (part is TextPart) part.text,
  ].join();

  Iterable<ToolCallPart> get toolCalls => parts.whereType<ToolCallPart>();
}
