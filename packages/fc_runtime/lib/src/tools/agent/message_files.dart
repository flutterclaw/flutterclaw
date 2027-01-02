import 'dart:math';
import 'dart:typed_data';

import 'package:fc_llm/fc_llm.dart';

import '../../api/tool.dart';
import '../../engine/user_files.dart';
import '../../kernel/kernel.dart';
import '../../services/media/mime_sniffer.dart';
import '../files/workspace_files.dart';
import '../tool_failure.dart';

/// The files of the workspace that `send_message` sends to somebody or gives to
/// whoever reads the answer.
final class MessageFiles {
  const MessageFiles(this._kernel);

  /// At a time.
  static const int most = 10;
  static const int _maxFileBytes = 50 * 1024 * 1024;

  final Kernel _kernel;

  /// Lets [files] go with the answer, wherever that is read.
  Future<ToolResult> withAnswer(List<String> files, ToolContext context) async {
    if (files.isEmpty) throw const ToolFailure('Name the files to attach.');
    if (files.length > most) {
      throw const ToolFailure('At most 10 files at a time.');
    }
    final media = <MediaPart>[
      for (final path in files) await attach(path, context),
    ];
    return ToolResult(
      text:
          filesForProgram(_kernel, context) ??
          'The files go to the person with your answer. Do not send them '
              'again, and do not write where they are stored.',
      media: media,
      isForUser: true,
    );
  }

  Future<MediaPart> attach(String path, ToolContext context) async {
    final files = WorkspaceFiles(context);
    final resolved = files.resolve(path);
    if (!files.exists(resolved)) throw ToolFailure('$path does not exist.');
    final bytes = files.read(resolved, maxBytes: _maxFileBytes);
    final name = files.relative(resolved).split('/').last;
    final attachment = await _kernel.media.import(
      Stream.value(bytes),
      name: name,
      // By its first bytes and its name: a messenger plays what it knows for a
      // sound or a video, and shows everything else as a file.
      mimeType: sniffMimeType(
        Uint8List.sublistView(bytes, 0, min(bytes.length, 512)),
        declared: '',
        name: name,
      ),
    );
    return MediaPart(
      mimeType: attachment.mimeType,
      blob: attachment.blob,
      name: name,
    );
  }
}
