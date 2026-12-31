import 'package:meta/meta.dart';

import '../model/content.dart';
import '../phone/phone_model.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';

/// Which files a provider can be sent, apart from what a model understands.
///
/// The catalog and the encoders both ask here. If each had its own list, a file
/// could be promised to a model and then be missing from the request.
@immutable
final class MediaRules {
  const MediaRules._({
    required this.images,
    this.audio = const {},
    this.takesVideo = false,
    this.takesPdf = false,
  });

  factory MediaRules.of(WireFormat wire, ProviderProfile profile) =>
      switch (wire) {
        WireFormat.anthropicMessages || WireFormat.bedrock =>
          const MediaRules._(images: _commonImages, takesPdf: true),
        // The Responses API has no part for sound.
        WireFormat.openAiResponses => const MediaRules._(
          images: _commonImages,
          takesPdf: true,
        ),
        WireFormat.gemini => const MediaRules._(
          images: _geminiImages,
          audio: _geminiAudio,
          takesVideo: true,
          takesPdf: true,
        ),
        // Which of its models see is said by the phone, for each.
        WireFormat.phone => const MediaRules._(
          images: PhoneModelState.pictureTypes,
        ),
        WireFormat.openAiChat => MediaRules._(
          images: _commonImages,
          audio: profile.audio,
          takesPdf: profile.documents != DocumentStyle.none,
        ),
      };

  /// MIME types of pictures.
  final Set<String> images;

  /// MIME types of sound.
  final Set<String> audio;
  final bool takesVideo;
  final bool takesPdf;

  /// The same as MIME types, for `ModelInfo.fileTypes`.
  Set<String> get types => {
    ...images,
    ...audio,
    if (takesVideo) 'video/*',
    if (takesPdf) 'application/pdf',
  };

  bool accepts(MediaPart part) =>
      images.contains(part.mimeType) ||
      audio.contains(part.mimeType) ||
      takesVideo && part.mimeType.startsWith('video/') ||
      takesPdf && part.isPdf;

  /// [inputs] of a model without those that never reach it.
  Set<String> narrow(Set<String> inputs) => {
    for (final input in inputs)
      if (switch (input) {
        'image' => images.isNotEmpty,
        'audio' => audio.isNotEmpty,
        'video' => takesVideo,
        'pdf' => takesPdf,
        _ => true,
      })
        input,
  };

  static const Set<String> _commonImages = {
    'image/jpeg',
    'image/png',
    'image/gif',
    'image/webp',
  };

  static const Set<String> _geminiImages = {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/heic',
    'image/heif',
  };

  static const Set<String> _geminiAudio = {
    'audio/wav',
    'audio/mp3',
    'audio/mpeg',
    'audio/aiff',
    'audio/aac',
    'audio/ogg',
    'audio/opus',
    'audio/flac',
    'audio/mp4',
    'audio/m4a',
    'audio/x-m4a',
    'audio/webm',
  };
}
