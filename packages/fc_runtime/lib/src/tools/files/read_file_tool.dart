import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:path/path.dart' as p;

import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../../kernel/kernel.dart';
import '../pipeline/result_shaper.dart';
import '../pipeline/spill_store.dart';
import '../policy/session_state.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'content_type.dart';
import 'documents/document_problem.dart';
import 'documents/document_text.dart';
import 'file_ledger.dart';
import 'text_decoding.dart';
import 'workspace_files.dart';

/// `read_file`: text with line numbers, also that of Office documents,
/// directories, and images as pictures.
final class ReadFileTool extends Tool
    implements PagesItsResults, HasVariableTrust {
  ReadFileTool(this._kernel, this._states, this._shaper);

  static const int _maxLines = 2000;

  /// Of a line the model asks for more of.
  static const int _maxPartLength = 20000;
  static const int _maxImageBytes = 15 * 1024 * 1024;
  static const int _maxEntries = 1000;

  final Kernel _kernel;
  final ToolSessionStates _states;
  final ResultShaper _shaper;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'read_file',
    description:
        'Read a text file with line numbers, the text of an Office document '
        '(docx, xlsx, xls, pptx, odt, ods, epub, rtf), look at an image, or list a '
        'directory. Use this instead of cat, head, tail or ls. Lines are '
        "'NUMBER|TEXT'. Long files come in pages; go on with offset, and in a "
        'long line with column.',
    parameters: schema(
      {
        'path': text('File or directory, relative to the workspace.'),
        'offset': integer(
          'First line to read, from 1; a negative number reads the last lines.',
          fallback: 1,
        ),
        'column': integer(
          'First character to read of the line at offset, from 1.',
          min: 1,
        ),
        'limit': integer('Most lines to read.', max: _maxLines, fallback: 2000),
      },
      required: ['path'],
    ),
    toolset: 'files',
    isEager: true,
    isParallelSafe: true,
    pathArguments: const ['path'],
  );

  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      switch (arguments.str('path')?.trim() ?? '') {
        final path => SpillStore.isUntrustedPath(path) || isInAttachments(path),
      };

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.str('path') ?? '',
        explanation: say('Reads a file in the workspace.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final path = arguments.requireStr('path').trim();
    if (SpillStore.isSpillPath(path)) {
      final bytes = _shaper.spill.read(path, sessionId: context.sessionId);
      if (bytes == null) {
        throw const ToolFailure(
          'This saved result does not exist or was deleted after a day.',
        );
      }
      return _page(
        path,
        utf8.decode(bytes, allowMalformed: true),
        arguments,
        context,
      );
    }
    final files = WorkspaceFiles(context);
    final resolved = files.resolve(path);
    final shown = files.relative(resolved);
    final type = files.typeOf(resolved);
    if (type == FileSystemEntityType.notFound) {
      throw ToolFailure('$shown does not exist.${_similar(files, resolved)}');
    }
    if (type == FileSystemEntityType.directory) {
      return _directory(resolved, shown);
    }
    final bytes = files.read(resolved);
    final image = sniffImage(bytes);
    if (image != null) return _image(shown, bytes, image);
    if (isPdf(bytes)) {
      throw ToolFailure('$shown is a PDF file. Open it with the tool `pdf`.');
    }
    void seen(int first, int last, int count, List<SeenPart> parts) => _states
        .of(context.sessionId)
        .files
        .sawLines(
          resolved,
          bytes,
          first: first,
          last: last,
          lineCount: count,
          parts: parts,
          callId: context.callId,
        );
    final isOfOthers = files.isOfOthersInTrash(resolved);
    final document = mayBeDocument(bytes)
        ? await _documentAt(resolved, shown, context)
        : null;
    if (document != null) {
      return _page(
        shown,
        document.text,
        arguments,
        context,
        note: document.isCut
            ? 'The document has more text than can be read here.'
            : null,
        quotesOthers: isOfOthers,
        // RTF is text all the same, so one that was read can be written anew.
        onShown:
            documentKindOf(bytes) == DocumentKind.richText && !document.isCut
            ? seen
            : null,
      );
    }
    final decoded = decodeText(bytes);
    if (decoded == null) {
      throw ToolFailure(
        '$shown is not a text file (${formatBytes(bytes.length)}) and cannot '
        'be read.',
      );
    }
    return _page(
      shown,
      decoded.text,
      arguments,
      context,
      note: switch (decoded.encoding) {
        'UTF-8' => null,
        'UTF-16' =>
          'This file is stored as UTF-16, so it cannot be edited with patch. '
              'Write a new one instead.',
        final guess =>
          'This file does not say how its characters are stored. It was read '
              'as $guess, which can be wrong. It cannot be edited with patch. '
              'Write a new one instead.',
      },
      quotesOthers: isOfOthers,
      onShown: seen,
    );
  }

  /// The text of an Office document; null for everything else.
  Future<DocumentText?> _documentAt(
    String resolved,
    String shown,
    ToolContext context,
  ) async {
    try {
      return await readDocument(resolved, cancel: context.cancel);
    } on DocumentProblem catch (problem) {
      throw ToolFailure('$shown cannot be read. ${problem.message}');
    }
  }

  ToolResult _page(
    String path,
    String text,
    JsonMap arguments,
    ToolContext context, {
    String? note,
    bool quotesOthers = false,
    void Function(int first, int last, int count, List<SeenPart> parts)?
    onShown,
  }) {
    if (text.trim().isEmpty) {
      onShown?.call(1, 0, 0, const []);
      return ToolResult(text: '$path is empty.', summary: path);
    }
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    if (lines.last.isEmpty) lines.removeLast();
    final count = lines.length;
    final limit = (arguments.integer('limit') ?? _maxLines).clamp(1, _maxLines);
    final offset = arguments.integer('offset') ?? 1;
    final first = offset < 0 ? max(1, count + offset + 1) : max(1, offset);
    if (first > count) {
      throw ToolFailure('$path has only $count lines.');
    }
    final column = arguments.integer('column');
    if (column != null && column > max(1, lines[first - 1].length)) {
      throw ToolFailure(
        'Line $first of $path has only ${lines[first - 1].length} characters.',
      );
    }
    final budget = min(_shaper.budgetFor(context.agentId), 100000);
    final out = StringBuffer();
    final parts = <SeenPart>[];
    var last = first - 1;
    var goesOn = false;
    while (last < count && last - first + 1 < limit && !goesOn) {
      final line = lines[last];
      final isAsked = column != null && last == first - 1;
      final shown = isAsked
          ? safeHead(_from(line, column), min(_maxPartLength, budget ~/ 2))
          : safeHead(line, maxLineLength);
      final from = isAsked ? line.length - _from(line, column).length : 0;
      final to = from + shown.length;
      final rest = line.length - to;
      // Whoever asks for a part wants the next one before the lines after it.
      goesOn = isAsked && rest > 0;
      final text = [
        if (from > 0) '…',
        shown,
        if (rest > 0)
          '… [$rest more characters in this line. Read on with '
              'offset=${last + 1}, column=${to + 1}.]',
      ].join();
      if (out.isNotEmpty && out.length + text.length + 10 > budget) break;
      out.writeln('${last + 1}|$text');
      last++;
      if (shown.length < line.length) {
        parts.add((line: last, from: from + 1, to: to, length: line.length));
      }
    }
    onShown?.call(first, last, count, parts);
    if (last < count && !goesOn) {
      out.write(
        '\n[Lines $first to $last of $count. Read on with offset=${last + 1}.]',
      );
    } else if (first > 1 && !goesOn) {
      out.write('\n[Lines $first to $last of $count.]');
    }
    if (note != null) out.write('\n[$note]');
    return ToolResult(
      text: out.toString().trimRight(),
      quotesOthers: quotesOthers,
      summary: first == 1 && last == count
          ? context.say('{path}, lines: {count}', {
              'path': path,
              'count': count,
            })
          : context.say('{path}, lines {first} to {last}', {
              'path': path,
              'first': first,
              'last': last,
            }),
      data: {'path': path, 'first': first, 'last': last, 'lines': count},
    );
  }

  /// [line] from [column] on, without half a character at the beginning.
  static String _from(String line, int column) =>
      safeTail(line, line.length - max(0, column - 1));

  Future<ToolResult> _image(String path, List<int> bytes, String type) async {
    if (bytes.length > _maxImageBytes) {
      throw ToolFailure(
        '$path is too large to look at (${formatBytes(bytes.length)}).',
      );
    }
    final attachment = await _kernel.media.import(
      Stream.value(bytes),
      name: p.posix.basename(path),
      mimeType: type,
    );
    return ToolResult(
      text: 'Image $path ($type, ${formatBytes(bytes.length)}).',
      media: [
        MediaPart(
          mimeType: type,
          blob: attachment.blob,
          name: p.posix.basename(path),
        ),
      ],
      summary: path,
    );
  }

  static ToolResult _directory(String resolved, String shown) {
    final directories = <String>[];
    final files = <String>[];
    for (final entry in Directory(resolved).listSync(followLinks: false)) {
      final name = p.posix.basename(entry.path);
      switch (entry) {
        case Directory():
          directories.add('$name/');
        case Link():
          files.add('$name (link)');
        case _:
          files.add('$name (${formatBytes(entry.statSync().size)})');
      }
    }
    directories.sort();
    files.sort();
    final all = [...directories, ...files];
    final name = shown == '.' ? 'The workspace' : '$shown/';
    return ToolResult(
      text: all.isEmpty
          ? '$name is empty.'
          : '$name has ${all.length} entries:\n'
                '${all.take(_maxEntries).join('\n')}'
                '${all.length > _maxEntries ? '\n… and ${all.length - _maxEntries} more' : ''}',
      summary: name,
    );
  }

  /// Names next to a missing file that look like it.
  static String _similar(WorkspaceFiles files, String resolved) {
    final parent = Directory(p.posix.dirname(resolved));
    if (!parent.existsSync()) return '';
    final wanted = p.posix.basenameWithoutExtension(resolved).toLowerCase();
    if (wanted.isEmpty) return '';
    final names = [
      for (final entry in parent.listSync(followLinks: false))
        if (_isLike(
          p.posix.basenameWithoutExtension(entry.path).toLowerCase(),
          wanted,
        ))
          files.relative(entry.path),
    ]..sort();
    return names.isEmpty ? '' : ' Did you mean ${names.take(5).join(' or ')}?';
  }

  static bool _isLike(String name, String wanted) =>
      name.isNotEmpty && (name.contains(wanted) || wanted.contains(name));
}
