import 'package:fc_core/fc_core.dart';

import '../../api/files.dart';
import '../../timeline/file_types.dart';
import '../line.dart';

/// A file on the machine that a message shows or mentions.
final class RemoteFile extends ChatFile {
  /// [anchor] is what mentions it: another message can mean a newer file under
  /// the same path.
  RemoteFile({
    required String path,
    required String anchor,
    String? mimeType,
    required this._line,
    required this._sessionId,
    required this._profile,
  }) : _path = path,
       super(
         id: '$anchor:$path',
         name: fileNameOf(path),
         mimeType: mimeType ?? mimeTypeOf(path),
       );

  final String _path;
  final HermesLine _line;
  final String _sessionId;
  final String _profile;

  @override
  Stream<List<int>> open() async* {
    final cancel = CancelToken();
    var isRead = false;
    try {
      final file = await _line.api.files.download(
        _path,
        profile: _profile,
        sessionId: _sessionId,
        cancel: cancel,
      );
      await for (final piece in file.content) {
        yield piece;
      }
      isRead = true;
    } on Object catch (error, stack) {
      Error.throwWithStackTrace(_line.troubleOf(error), stack);
    } finally {
      if (!isRead) cancel.cancel('Nobody reads the file any more');
    }
  }
}
