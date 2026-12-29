import 'dart:math';

import 'package:fc_llm/fc_llm.dart' show MediaPart;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:path/path.dart' as p;

import '../../phone/papers.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/schema.dart';

/// Reads PDF files of the workspace, a few pages at a time.
final class PdfTool extends PhoneTool {
  const PdfTool();

  static const int _maxChars = 24000;
  static const int _maxPages = 50;
  static const int _maxPictures = 4;
  static const int _maxFiles = 10;

  @override
  HostTool? offer(Phone phone) => phone.papers == null
      ? null
      : HostTool(
          descriptor: ToolDescriptor(
            name: 'pdf',
            toolset: 'documents',
            description:
                'Reads a PDF file of the workspace or at a web address: how '
                'many pages it has and their text, or pictures of up to '
                '$_maxPictures pages for scans, tables and layouts. Long files '
                'come in parts. Several files are read in one call, each with '
                'its share of the text.',
            hasUntrustedOutput: true,
            pathArguments: const ['path', 'paths'],
            parameters: schema({
              'path': string('A file of the workspace'),
              'paths': array(
                string(),
                'Instead of path: up to $_maxFiles files, as text',
              ),
              'url': string(
                'Instead of path: its address on the web. A copy is saved in '
                'the workspace',
              ),
              'pages': string('Such as 3, 5-9 or 12-; default from page 1'),
              'offset': integer('Character of the first page to go on from'),
              'as': choice(['text', 'pictures'], 'Default text'),
              'password': string('Only one the user gave you'),
            }),
          ),
          download: (address: 'url', path: 'path'),
        );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final names = _names(args);
    if (names.length > 1) return _several(request, names);
    final path = request.workspace.existingFile(names.single);
    final wanted = args.text('pages', max: 200);
    final offset = args.integer('offset', min: 0, max: 100000000) ?? 0;
    final asPictures = args.choice('as', const ['text', 'pictures'], 'text');
    final paper = await request.wait(
      request.phone.papers!.open(path, password: args.text('password')),
      discard: (late) => late.close().ignore(),
    );
    try {
      final count = paper.pages;
      if (count < 1) throw const PhoneToolError('The PDF has no pages.');
      final pages = readPages(wanted, count);
      final name = p.basename(path);
      return asPictures == 'pictures'
          ? await _pictures(request, paper, pages, name)
          : await _text(request, paper, pages, name, offset: offset);
    } finally {
      await paper.close();
    }
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final say = request.say;
    return card(
      say,
      say('Read a PDF file'),
      explanation: say('It reads a file of its workspace.'),
      // Before the download there is only the address.
      files: args.has('path') || args.has('paths')
          ? _names(args)
          : [args.require('url')],
      lines: [
        detail(
          say,
          args.text('pages', max: 200),
          (text) => say('Pages: {text}', {'text': text}),
        ),
      ],
      always: (scope: 'read', label: say('reading PDF files of its workspace')),
    );
  }

  static List<String> _names(Arguments args) {
    final names = {
      ?args.text('path', max: 4096),
      ...?args.texts('paths', max: _maxFiles, maxLength: 4096),
    };
    if (names.isEmpty) throw const PhoneToolError('"path" is missing.');
    if (names.length > _maxFiles) {
      throw const PhoneToolError(
        'At most $_maxFiles files can be read in one call.',
      );
    }
    return names.toList();
  }

  /// The text of all [names]. What short ones leave of their share goes to the
  /// longer ones, and a file that cannot be read does not spoil the others.
  Future<ToolResult> _several(ToolRequest request, List<String> names) async {
    final args = request.arguments;
    final wanted = args.text('pages', max: 200);
    if (args.has('offset') ||
        args.choice('as', const ['text', 'pictures'], 'text') == 'pictures') {
      throw const PhoneToolError(
        '"offset" and pictures are for one file at a time.',
      );
    }
    final texts = <String, String>{};
    final papers = <String, Paper>{};
    try {
      for (final name in names) {
        try {
          final paper = await request.wait(
            request.phone.papers!.open(
              request.workspace.existingFile(name),
              password: args.text('password'),
            ),
            discard: (late) => late.close().ignore(),
          );
          papers[name] = paper;
        } on Exception catch (error) {
          final reason = _reasonOf(error);
          if (reason == null) rethrow;
          texts[name] = '$name: $reason';
        }
      }
      final shortestFirst = papers.entries.toList()
        ..sort((a, b) => a.value.pages.compareTo(b.value.pages));
      var room = _maxChars;
      for (final (index, MapEntry(key: name, value: paper))
          in shortestFirst.indexed) {
        try {
          if (paper.pages < 1) {
            throw const PhoneToolError('The PDF has no pages.');
          }
          final read = await _text(
            request,
            paper,
            readPages(wanted, paper.pages),
            name,
            offset: 0,
            room: room ~/ (shortestFirst.length - index),
          );
          texts[name] = read.text;
          room = max(room - read.text.length, 0);
        } on Exception catch (error) {
          final reason = _reasonOf(error);
          if (reason == null) rethrow;
          texts[name] = '$name: $reason';
        }
      }
    } finally {
      for (final paper in papers.values) {
        await paper.close();
      }
    }
    if (papers.isEmpty) throw PhoneToolError(texts.values.join('\n'));
    return ToolResult(
      text: [for (final name in names) texts[name]].join('\n\n---\n\n'),
      summary: request.say('Files read: {count}', {'count': papers.length}),
    );
  }

  /// Null for what is not about the file, such as a cancelled call.
  static String? _reasonOf(Exception error) => switch (error) {
    PhoneToolError(:final message) ||
    PhoneFailed(:final message) ||
    PhoneUnavailable(:final message) => message,
    _ => null,
  };

  Future<ToolResult> _text(
    ToolRequest request,
    Paper paper,
    List<int> pages,
    String name, {
    required int offset,
    int room = _maxChars,
  }) async {
    final first = (await request.wait(paper.text(pages.first))).trim();
    if (offset >= max(first.length, 1)) {
      throw PhoneToolError(
        'Page ${pages.first} has only ${first.length} characters.',
      );
    }
    final end = _endOfPart(first, offset, room);
    final isWhole = end == first.length;
    final parts = [
      '[Page ${pages.first}${offset == 0 ? '' : ' from character $offset'}]\n'
          '${first.isEmpty ? '(no text)' : first.substring(offset, end)}',
    ];
    var length = end - offset;
    var empty = first.isEmpty ? 1 : 0;
    var read = isWhole ? 1 : 0;
    for (final page in isWhole ? pages.take(_maxPages).skip(1) : <int>[]) {
      final text = (await request.wait(paper.text(page))).trim();
      if (length + text.length > room) break;
      read++;
      if (text.isEmpty) empty++;
      length += text.length;
      parts.add('[Page $page]\n${text.isEmpty ? '(no text)' : text}');
    }
    return ToolResult(
      text: [
        '$name, ${_count(paper.pages)}.',
        ...parts,
        if (empty > 0)
          '$empty of these pages have no text and may be scans: use as '
              'pictures.',
        ?_rest(pages, read, offset: isWhole ? 0 : end),
      ].join('\n\n'),
      summary: request.say('Pages read: {count}', {'count': parts.length}),
    );
  }

  /// Where to stop in a page that is too long to be read at once.
  static int _endOfPart(String text, int offset, int room) {
    final end = min(text.length, offset + room);
    // Not between the two halves of a character.
    final isInside =
        end < text.length && text.codeUnitAt(end) & 0xfc00 == 0xdc00;
    return isInside ? end - 1 : end;
  }

  Future<ToolResult> _pictures(
    ToolRequest request,
    Paper paper,
    List<int> pages,
    String name,
  ) async {
    final media = <MediaPart>[];
    final shown = pages.take(_maxPictures).toList();
    for (final page in shown) {
      final file = await request.wait(
        paper.picture(page),
        discard: WorkspaceFolder.discard,
      );
      var isKept = false;
      try {
        final ending = file.mimeType == 'image/png' ? 'png' : 'jpg';
        final part = await request.media.attach(
          file.path,
          mimeType: file.mimeType,
          name: '${p.basenameWithoutExtension(name)}-$page.$ending',
        );
        isKept = part.blob.path == file.path;
        media.add(part);
      } finally {
        if (!isKept) WorkspaceFolder.discard(file);
      }
    }
    return ToolResult(
      text: [
        '$name, ${_count(paper.pages)}. Pictures of '
            '${shown.length == 1 ? 'page' : 'pages'} ${shown.join(', ')}.',
        ?_rest(pages, shown.length),
      ].join('\n'),
      media: media,
      summary: request.say('Pages looked at: {count}', {'count': shown.length}),
    );
  }

  static String _count(int pages) => pages == 1 ? '1 page' : '$pages pages';

  /// How to go on after the first [done] of [pages], at the character [offset]
  /// of the next one.
  static String? _rest(List<int> pages, int done, {int offset = 0}) =>
      done >= pages.length
      ? null
      : 'The rest: call pdf again with pages ${writePages(pages.sublist(done))}'
            '${offset == 0 ? '' : ' and offset $offset'}.';
}

/// Reads `3`, `5-9`, `12-` and lists of them such as `1, 4-6`.
List<int> readPages(String? text, int count) {
  if (text == null) return [for (var page = 1; page <= count; page++) page];
  final pages = <int>{};
  for (final part in text.split(RegExp('[,;]'))) {
    final match = RegExp(r'^\s*(\d{1,6})\s*(?:([-\u2013])\s*(\d{1,6})?)?\s*$')
        .firstMatch(part);
    if (match == null) {
      throw const PhoneToolError('"pages" must be like 3, 5-9, 12- or 1, 4-6.');
    }
    final first = int.parse(match[1]!);
    final last = match[2] == null
        ? first
        : match[3] == null
        ? count
        : int.parse(match[3]!);
    if (first < 1 || first > count || last < first) {
      throw PhoneToolError(
        'The PDF has pages 1 to $count. "${part.trim()}" is not among them.',
      );
    }
    for (var page = first; page <= min(last, count); page++) {
      pages.add(page);
    }
  }
  return pages.toList()..sort();
}

/// The shortest text [readPages] understands for sorted [pages].
String writePages(List<int> pages) {
  final parts = <String>[];
  for (var i = 0; i < pages.length; i++) {
    final first = pages[i];
    while (i + 1 < pages.length && pages[i + 1] == pages[i] + 1) {
      i++;
    }
    parts.add(first == pages[i] ? '$first' : '$first-${pages[i]}');
  }
  return parts.length <= 12 ? parts.join(', ') : '${pages.first}-${pages.last}';
}
