import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../api/tool.dart';
import '../attachments/attachment_place.dart';
import '../kernel/kernel.dart';
import '../services/media/mime_sniffer.dart';
import '../tools/files/content_type.dart';
import '../tools/files/workspace_files.dart';
import '../tools/pipeline/json_limits.dart';
import '../tools/text_window.dart';
import '../tools/tool_failure.dart';
import '../tools/web/download.dart' show freePlaceIn, safeFileName, withEnding;

/// Turns what the tools of one server return into what the agent can use.
///
/// Files go into the folder of the attachments, where tools find them and
/// whoever reads them is told that somebody else wrote them.
final class McpResults {
  const McpResults(this._kernel, this._server, {this.reader});

  static const int _maxBytes = 15 * 1024 * 1024;

  final Kernel _kernel;
  final String _server;

  /// The tool that reads what the server only links to, if there is one.
  final String? reader;

  Future<ToolResult> read(JsonMap result, ToolContext context) async {
    final texts = <String>[];
    final media = <MediaPart>[];
    for (final block in result.objects('content')) {
      final kind = block.str('type');
      final resource = block.object('resource');
      switch (kind) {
        case 'text':
          texts.add(block.str('text') ?? '');
        case 'image' || 'audio':
          final bytes = _decoded(block.str('data') ?? '').bytes;
          final part = bytes == null
              ? null
              : await _shown(
                  bytes,
                  block.str('mimeType') ?? '',
                  name: '$_server $kind',
                  isImage: kind == 'image',
                );
          if (part == null) {
            texts.add('[The server sent $kind data that cannot be read.]');
          } else {
            media.add(part);
          }
        case 'resource' when resource != null:
          if (resource.str('text') case final text?) {
            texts.add(text);
          } else {
            final taken = await _file(resource, context);
            texts.add('[${taken.text}]');
            if (taken.media case final part?) media.add(part);
          }
        case 'resource_link':
          texts.add('[${_linked(block)}]');
        default:
          texts.add(
            '[The server sent "$kind" content, which is not supported.]',
          );
      }
    }
    final structured = result['structuredContent'];
    return ToolResult(
      text: [
        texts.join('\n\n').trim(),
        if (structured != null && !_says(texts, structured))
          jsonEncode(structured),
      ].where((part) => part.isNotEmpty).join('\n\n'),
      isError: result.flag('isError'),
      media: media,
      summary: result.flag('isError') ? context.say('Failed') : null,
      data: asJsonMap(structured) ?? const {},
    );
  }

  /// Whether [texts] have the data in [structured] already. Servers repeat it as
  /// JSON for older clients. FastMCP wraps what is no object as `result`, and
  /// sends each item of a list as a text of its own.
  static bool _says(List<String> texts, Object structured) {
    final values = [for (final text in texts) _valueOf(text)];
    bool isAt(int index, Object? value) =>
        texts[index] == value || values[index] == canonicalJson(value);
    final wrapped = switch (asJsonMap(structured)) {
      {'result': final inner} && final map when map.length == 1 => inner,
      _ => structured,
    };
    final all = canonicalJson(structured);
    final inner = canonicalJson(wrapped);
    return texts.contains(wrapped) ||
        values.contains(all) ||
        values.contains(inner) ||
        wrapped is List &&
            wrapped.length == texts.length &&
            wrapped.indexed.every((item) => isAt(item.$1, item.$2));
  }

  /// The JSON in [text] in a form that can be compared, or null when it is none.
  static String? _valueOf(String text) {
    try {
      final decoded = jsonDecode(text);
      return jsonProblem(decoded) == null ? canonicalJson(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  String _linked(JsonMap link) {
    final uri = link.str('uri') ?? '';
    final name = link.str('name') ?? '';
    final how = reader != null
        ? '. Read it with $reader.'
        : uri.startsWith('https://')
        ? '. web_download can fetch it if it is open to everybody.'
        : '';
    return 'A file on the server: $name $uri$how';
  }

  /// Takes over the file in [resource] and says where it is.
  Future<({String text, MediaPart? media})> _file(
    JsonMap resource,
    ToolContext context,
  ) async {
    final uri = oneLine(resource.str('uri') ?? 'unnamed', 500);
    final declared = resource.str('mimeType') ?? '';
    final about = '$uri, ${declared.isEmpty ? 'unknown type' : declared}';
    final data = resource.str('blob');
    if (data == null) return (text: 'A file: $about', media: null);
    final (:bytes, :problem) = _decoded(data);
    if (bytes == null) {
      return (text: 'A file: $about. It was not saved: $problem.', media: null);
    }
    final given = safeFileName(_nameIn(uri));
    final head = Uint8List.sublistView(bytes, 0, min(bytes.length, 8192));
    final type = sniffMimeType(head, declared: declared, name: given);
    final name = withEnding(given, type);
    for (final isImage in [true, false]) {
      final part = await _shown(bytes, type, name: name, isImage: isImage);
      if (part != null) {
        return (text: 'A file: $uri, ${part.mimeType}', media: part);
      }
    }
    try {
      final files = WorkspaceFiles(context);
      final place = freePlaceIn(attachmentsFolder, files, name);
      files.write(place, bytes);
      return (
        text:
            'A file: $uri, $type, ${formatBytes(bytes.length)}. It was saved '
            'as ${files.relative(place)}',
        media: null,
      );
    } on ToolFailure catch (failure) {
      // The call itself has worked.
      return (
        text: 'A file: $about. It was not saved: ${failure.message}',
        media: null,
      );
    }
  }

  /// The last part of an address. It can have any form that the server likes.
  static String _nameIn(String uri) {
    final path = uri.split(RegExp('[?#]')).first;
    final name = path
        .split('/')
        .lastWhere((part) => part.isNotEmpty, orElse: () => '');
    return decodedPart(name) ?? name;
  }

  static ({Uint8List? bytes, String problem}) _decoded(String data) {
    if (data.length > _maxBytes * 4 ~/ 3) {
      return (
        bytes: null,
        problem: 'it is larger than ${formatBytes(_maxBytes)}',
      );
    }
    try {
      final bytes = base64.decode(
        base64.normalize(data.replaceAll(RegExp(r'\s'), '')),
      );
      return (bytes: bytes, problem: '');
    } on FormatException {
      return (bytes: null, problem: 'its content cannot be read');
    }
  }

  /// A picture or a recording for the conversation, or null when it is none.
  Future<MediaPart?> _shown(
    Uint8List bytes,
    String mimeType, {
    required String name,
    required bool isImage,
  }) async {
    // What the bytes are counts, not what the server calls them.
    final type = isImage ? sniffImage(bytes) : mimeType;
    if (type == null || (!isImage && !type.startsWith('audio/'))) return null;
    final attachment = await _kernel.media.import(
      Stream.value(bytes),
      name: name,
      mimeType: type,
    );
    return MediaPart(
      mimeType: type,
      blob: attachment.blob,
      name: attachment.name,
    );
  }
}
