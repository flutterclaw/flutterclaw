import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../model/content.dart';
import '../model/model_info.dart';

final Logger _log = Logger('fc.llm.media');

/// Images every vision model takes. Phones also produce HEIC, which only
/// Gemini reads; the runtime converts it before it gets here.
const Set<String> commonImageTypes = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
};

/// Converts text and media into the blocks of one wire format.
final class ContentEncoder {
  const ContentEncoder({
    required this.model,
    required this.text,
    required this.media,
    required this.accepts,
  });

  final ModelInfo model;
  final JsonMap Function(String text) text;

  /// Builds the block for a file, given its base64.
  final JsonMap Function(MediaPart part, String base64) media;

  /// Whether the format has a block for this kind of file.
  final bool Function(MediaPart part) accepts;

  /// Encodes the text and media of [parts]; other parts are skipped, and so is
  /// blank text, which several providers refuse.
  ///
  /// A file the model cannot take, or that was deleted, becomes a note, so the
  /// model knows that something was there and old conversations keep working.
  Future<List<JsonMap>> encode(Iterable<ContentPart> parts) async {
    final blocks = <JsonMap>[];
    for (final part in parts) {
      switch (part) {
        case TextPart(text: final content):
          if (content.trim().isNotEmpty) blocks.add(text(content));
        case MediaPart():
          blocks.add(await _file(part));
        case ToolCallPart() || ToolResultPart():
          break;
      }
    }
    return blocks;
  }

  Future<JsonMap> _file(MediaPart part) async {
    final label = part.name ?? part.mimeType;
    if (!_modelReads(part) || !accepts(part)) {
      return text('[Attachment "$label" left out: this model cannot read it.]');
    }
    try {
      final bytes = await File(part.blob.path).readAsBytes();
      return media(part, base64Encode(bytes));
    } on FileSystemException catch (error) {
      _log.warning('Attachment is gone: ${error.osError?.message}');
      return text('[Attachment "$label" is no longer available.]');
    }
  }

  bool _modelReads(MediaPart part) {
    if (model.isEstimate) return true;
    final kind = part.isPdf ? 'pdf' : part.mimeType.split('/').first;
    return model.inputs.contains(kind);
  }
}

/// A `data:` URL.
String dataUrl(MediaPart part, String base64) =>
    'data:${part.mimeType};base64,$base64';

/// `mp3`, `wav` and so on, as formats that name audio by file type want it.
String audioFormat(String mimeType) => switch (mimeType) {
  'audio/mpeg' || 'audio/mp3' => 'mp3',
  'audio/x-wav' || 'audio/wave' || 'audio/wav' => 'wav',
  'audio/mp4' || 'audio/x-m4a' || 'audio/m4a' => 'm4a',
  final other => other.split('/').last.replaceFirst('x-', ''),
};
