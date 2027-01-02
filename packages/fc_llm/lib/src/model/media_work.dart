import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'content.dart';
import 'model_info.dart';
import 'request.dart';
import 'usage.dart';

/// Work on sound and pictures that is not a conversation.
enum MediaTask {
  /// Writes down what is said in a recording.
  transcribe,

  /// Makes pictures from words, or from other pictures.
  makeImages,
}

/// A model that does one kind of [MediaTask].
@immutable
final class MediaModel {
  const MediaModel({
    required this.ref,
    required this.task,
    this.name,
    this.inputs = const {},
    this.maxBytes = 25 * 1024 * 1024,
    this.price,
    this.perSecond,
    this.perImage,
  });

  final ModelRef ref;
  final MediaTask task;

  /// For people. Null where only the id is known.
  final String? name;

  /// MIME types of the files it reads: sound, or pictures to start from. Empty
  /// when it only reads words.
  final Set<String> inputs;

  /// Size of the largest file it accepts.
  final int maxBytes;

  /// Prices in dollars, used where the provider does not say what a call cost.
  final ModelPrice? price;
  final double? perSecond;
  final double? perImage;

  bool reads(MediaPart file) =>
      inputs.contains(file.mimeType) && file.blob.bytes <= maxBytes;
}

@immutable
final class TranscriptionRequest {
  const TranscriptionRequest({
    required this.model,
    required this.sound,
    required this.cancel,
    this.language,
    this.isGuess = false,
  });

  final ModelRef model;
  final MediaPart sound;

  /// ISO 639-1 code of what is spoken, such as `de`. Null lets the model find
  /// out.
  final String? language;

  /// Nobody said that the server can do this. A refusal then says nothing about
  /// its key, which goes on with conversations.
  final bool isGuess;
  final CancelToken cancel;
}

@immutable
final class Transcription {
  const Transcription(this.text, {this.usage = LlmUsage.zero, this.costUsd});

  /// Empty when nothing is said.
  final String text;
  final LlmUsage usage;

  /// Null when neither the provider nor the catalog knows it.
  final double? costUsd;
}

enum ImageShape { square, tall, wide }

/// How carefully a picture is made. Better ones take longer and cost more.
enum ImageQuality { low, medium, high }

@immutable
final class ImageRequest {
  const ImageRequest({
    required this.model,
    required this.prompt,
    required this.cancel,
    this.shape = ImageShape.square,
    this.sources = const [],
    this.count = 1,
    this.quality,
  });

  final ModelRef model;
  final String prompt;

  /// Null leaves it to the model, which keeps the one of the picture it
  /// changes.
  final ImageShape? shape;

  /// Pictures to change or to be guided by, the most important first.
  final List<MediaPart> sources;
  final int count;

  /// Null leaves it to the model. Those that know no quality ignore it.
  final ImageQuality? quality;
  final CancelToken cancel;
}

@immutable
final class MadeImage {
  const MadeImage(this.bytes, this.mimeType);

  final Uint8List bytes;
  final String mimeType;
}

@immutable
final class MadeImages {
  const MadeImages(
    this.images, {
    this.addresses = const [],
    this.usage = LlmUsage.zero,
    this.costUsd,
  });

  /// At least one, here or in [addresses].
  final List<MadeImage> images;

  /// Where some servers leave their pictures for a while instead of sending
  /// them.
  final List<Uri> addresses;
  final LlmUsage usage;
  final double? costUsd;
}

/// Models that work on sound and pictures.
abstract interface class MediaClient {
  /// Models of a provider for [task], best first. Empty when it has none that
  /// can be reached with a key of the user.
  List<MediaModel> mediaModels(String providerId, MediaTask task);

  /// What is known about [ref], also when it is not one of [mediaModels]
  /// because the user wrote its name into the settings. Null when its provider
  /// has no way to do [task].
  MediaModel? mediaModel(ModelRef ref, MediaTask task);

  /// Throws an `LlmException`.
  Future<Transcription> transcribe(TranscriptionRequest request);

  /// Throws an `LlmException`; its failure is `contentPolicy` when the provider
  /// does not want to make the picture.
  Future<MadeImages> makeImages(ImageRequest request);
}
