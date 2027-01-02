import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../api/refusal.dart';
import '../kernel/kernel.dart';
import 'file_notes.dart';

final Logger _log = Logger('fc.attachments');

/// Makes copies of pictures for models.
///
/// A phone takes photos of many megabytes, some in a format that few models
/// read. A model scales them down anyway, and each request of a chat uploads
/// all its pictures again. The phone does the work, so there are no copies
/// where the agent runs without one.
final class PictureCopies {
  PictureCopies(this._kernel);

  /// Text on a photographed page is still legible, and no provider refuses it.
  static const int usualSide = 2048;

  /// After a provider has refused the usual copies.
  static const int smallSide = 1024;

  /// A picture of up to so many bytes is sent as it is. Screenshots and what
  /// messengers send are smaller.
  static const int _mostBytes = 1000000;

  static const Set<String> _commonTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
  };

  final Kernel _kernel;

  /// Whether most models read [file] as it is.
  static bool isCommon(MediaPart file) => _commonTypes.contains(file.mimeType);

  /// Whether a model gets a copy of [file], or has to be told why not. [model]
  /// is the one that is going to be asked.
  bool needs(MediaPart file, ModelInfo? model) =>
      file.isImage &&
      isSentAsMedia(file) &&
      file.modelCopy == null &&
      file.refusal == null &&
      (!isCommon(file) ||
          // As a copy a moving picture would stand still.
          file.blob.bytes > _mostBytes && file.mimeType != 'image/gif' ||
          _cannotRead(model, file));

  /// [file] with a copy if it [needs] one. When there can be none and [model]
  /// does not read the format, it gets a note that says so.
  Future<MediaPart> prepare(
    MediaPart file,
    ModelInfo? model, {
    required CancelToken cancel,
  }) async {
    if (!needs(file, model)) return file;
    final isReadable = isCommon(file) && !_cannotRead(model, file);
    final BlobRef? copy;
    try {
      copy = await make(file, maxSide: usualSide, cancel: cancel);
    } on RuntimeRefusal catch (error) {
      // There may be room for it the next time.
      _log.warning(
        'The copy of a picture could not be stored: ${error.detail}',
      );
      return file;
    }
    if (copy != null && (!isReadable || copy.bytes < file.blob.bytes)) {
      return file.withModelCopy(copy);
    }
    return _cannotRead(model, file)
        ? file.withRefusal(unreadableNote(file))
        : file;
  }

  /// A JPEG of [file] in the store. Null when the phone cannot make one. Throws
  /// a [RuntimeRefusal] when there is no room for it.
  Future<BlobRef?> make(
    MediaPart file, {
    required int maxSide,
    required CancelToken cancel,
  }) async {
    final jpeg = await cancel.race(
      _kernel.host.copyPicture(
        file.blob.path,
        maxSide: maxSide,
        cancel: cancel,
      ),
    );
    cancel.throwIfCancelled();
    if (jpeg == null || jpeg.isEmpty) return null;
    final stored = await _kernel.media.import(
      Stream.value(jpeg),
      name: '${p.basenameWithoutExtension(file.name ?? 'picture')}.jpg',
      mimeType: 'image/jpeg',
    );
    return stored.blob;
  }

  /// Whether [model] sees pictures, but not such a one.
  static bool _cannotRead(ModelInfo? model, MediaPart file) =>
      model != null && model.supportsImages && !model.reads(file);
}
