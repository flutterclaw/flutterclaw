import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import 'content_type.dart';
import 'gitignore.dart';

enum SearchOutput { content, files, count }

/// What to look for. Only plain values, because it is sent to an isolate.
final class SearchRequest {
  const SearchRequest({
    required this.root,
    required this.start,
    required this.pattern,
    required this.isNameSearch,
    this.fileGlob,
    this.context = 0,
    this.output = SearchOutput.content,
    this.newestFirst = false,
    this.offset = 0,
    this.limit = 50,
    this.maxFiles = 50000,
    this.maxTime = const Duration(seconds: 20),
  });

  /// The workspace; paths in the result are relative to it.
  final String root;

  /// Where the search begins: a directory or a file.
  final String start;
  final String pattern;
  final bool isNameSearch;
  final String? fileGlob;
  final int context;
  final SearchOutput output;
  final bool newestFirst;
  final int offset;
  final int limit;
  final int maxFiles;
  final Duration maxTime;
}

final class SearchResult {
  const SearchResult({
    required this.lines,
    required this.total,
    this.isPartial = false,
    this.problem,
  });

  /// Rows to show, already cut to offset and limit.
  final List<String> lines;

  /// Matches that were found, of which [lines] shows some.
  final int total;

  /// The search stopped at a limit, so there may be more.
  final bool isPartial;

  /// Why nothing could be searched, such as an invalid pattern.
  final String? problem;
}

/// Searches in an isolate of its own, so that neither a large workspace nor a
/// pattern that backtracks for ever holds up the app. It is killed when
/// [cancel] fires or [SearchRequest.maxTime] has passed twice.
Future<SearchResult> searchFiles(
  SearchRequest request, {
  required CancelToken cancel,
}) async {
  cancel.throwIfCancelled();
  final port = ReceivePort();
  final isolate = await Isolate.spawn(
    _searchIsolate,
    (request, port.sendPort),
    onExit: port.sendPort,
    onError: port.sendPort,
    errorsAreFatal: true,
    debugName: 'file search',
  );
  final result = Completer<SearchResult>();
  void finish(SearchResult value) {
    if (!result.isCompleted) result.complete(value);
  }

  final subscription = port.listen(
    (message) => finish(
      message is SearchResult
          ? message
          : const SearchResult(
              lines: [],
              total: 0,
              problem: 'The search failed.',
            ),
    ),
  );
  final timer = Timer(
    request.maxTime * 2,
    () => finish(
      const SearchResult(
        lines: [],
        total: 0,
        problem:
            'The search took too long. Use a simpler pattern or a smaller '
            'directory.',
      ),
    ),
  );
  try {
    return await cancel.race(result.future);
  } finally {
    timer.cancel();
    isolate.kill(priority: Isolate.immediate);
    await subscription.cancel();
    port.close();
  }
}

void _searchIsolate((SearchRequest, SendPort) message) {
  final (request, port) = message;
  Isolate.exit(port, searchFilesSync(request));
}

/// The search itself.
SearchResult searchFilesSync(SearchRequest request) {
  try {
    return _Search(request).run();
  } on FormatException catch (error) {
    return SearchResult(
      lines: const [],
      total: 0,
      problem:
          'The pattern is not a valid regular expression: ${error.message}. '
          'Escape characters such as ( [ { with a backslash.',
    );
  }
}

final class _Search {
  _Search(this._request);

  static const int _maxFileBytes = 4 * 1024 * 1024;
  static const int _maxLineLength = 400;

  /// Never searched, ignored by Git or not.
  static const Set<String> _alwaysSkipped = {'.git', '.trash', '.DS_Store'};

  final SearchRequest _request;
  final Stopwatch _watch = Stopwatch()..start();
  int _seen = 0;
  bool _isPartial = false;

  bool get _isOver =>
      _seen >= _request.maxFiles || _watch.elapsed > _request.maxTime;

  SearchResult run() => _request.isNameSearch ? _byName() : _byContent();

  String _relative(String path) => p.posix.relative(path, from: _request.root);

  SearchResult _byName() {
    // A pattern without a slash is about the name, one with a slash about the
    // path. A plain word finds every name that contains it.
    var text = _request.pattern;
    if (!text.contains(RegExp(r'[*?[{]'))) text = '*$text*';
    final glob = globPattern(
      text.contains('/') && !text.startsWith('**/') && !text.startsWith('/')
          ? '**/$text'
          : text.startsWith('/')
          ? text.substring(1)
          : text,
      ignoreCase: true,
    );
    final onPath = text.contains('/');
    final found = <String>[];
    for (final file in _walk()) {
      final path = _relative(file.path);
      if (glob.hasMatch(onPath ? path : p.posix.basename(path))) {
        found.add(path);
        // Enough for this page and to know that there are more.
        if (!_request.newestFirst && found.length > 10000) {
          _isPartial = true;
          break;
        }
      }
    }
    if (_request.newestFirst) {
      final times = {
        for (final path in found)
          path: FileStat.statSync(p.posix.join(_request.root, path)).modified,
      };
      found.sort((a, b) => times[b]!.compareTo(times[a]!));
    }
    return _page(found, found.length);
  }

  SearchResult _byContent() {
    final pattern = RegExp(_request.pattern, unicode: _isUnicode);
    final rows = <String>[];
    var total = 0;
    final wanted = _request.offset + _request.limit;
    final glob = _request.fileGlob == null
        ? null
        : globPattern(_request.fileGlob!, ignoreCase: true);
    final onPath = _request.fileGlob?.contains('/') ?? false;
    for (final file in _walk()) {
      final path = _relative(file.path);
      if (glob != null &&
          !glob.hasMatch(onPath ? path : p.posix.basename(path))) {
        continue;
      }
      final lines = _linesOf(file);
      if (lines == null) continue;
      final hits = <int>[];
      for (var i = 0; i < lines.length; i++) {
        if (pattern.hasMatch(lines[i])) hits.add(i);
        if (i % 1000 == 999 && _watch.elapsed > _request.maxTime) {
          _isPartial = true;
          break;
        }
      }
      if (hits.isEmpty) continue;
      switch (_request.output) {
        case SearchOutput.files:
          total++;
          rows.add(path);
        case SearchOutput.count:
          total++;
          rows.add('$path: ${hits.length}');
        case SearchOutput.content:
          _addHits(rows, path, lines, hits, total, wanted);
          total += hits.length;
      }
      if (total > wanted + 5000) {
        _isPartial = true;
        break;
      }
    }
    return _request.output == SearchOutput.content
        ? SearchResult(lines: rows, total: total, isPartial: _isPartial)
        : _page(rows, total);
  }

  /// `\p{…}` needs the Unicode mode, which on the other hand rejects escapes
  /// that are harmless otherwise.
  bool get _isUnicode => _request.pattern.contains(r'\p{');

  void _addHits(
    List<String> rows,
    String path,
    List<String> lines,
    List<int> hits,
    int before,
    int wanted,
  ) {
    var lastShown = -1;
    for (final (index, hit) in hits.indexed) {
      final number = before + index;
      if (number < _request.offset || number >= wanted) continue;
      final from = (hit - _request.context).clamp(0, lines.length);
      final to = (hit + _request.context + 1).clamp(0, lines.length);
      if (_request.context > 0 && rows.isNotEmpty && from > lastShown + 1) {
        rows.add('--');
      }
      for (var i = from > lastShown ? from : lastShown + 1; i < to; i++) {
        final isHit = hits.contains(i);
        final line = lines[i].length > _maxLineLength
            ? '${lines[i].substring(0, _maxLineLength)}…'
            : lines[i];
        rows.add(isHit ? '$path:${i + 1}:$line' : '$path-${i + 1}-$line');
        lastShown = i;
      }
    }
  }

  List<String>? _linesOf(File file) {
    try {
      if (file.statSync().size > _maxFileBytes) return null;
      final bytes = file.readAsBytesSync();
      if (looksBinary(bytes)) return null;
      return const LineSplitter().convert(
        utf8.decode(bytes, allowMalformed: true),
      );
    } on FileSystemException {
      return null; // Deleted meanwhile, or not readable.
    }
  }

  SearchResult _page(List<String> all, int total) => SearchResult(
    lines: all.skip(_request.offset).take(_request.limit).toList(),
    total: total,
    isPartial: _isPartial,
  );

  /// Files below the start, sorted by name within each directory. Links are not
  /// followed, so nothing outside is reached and no circle can occur.
  Iterable<File> _walk() sync* {
    final type = FileSystemEntity.typeSync(_request.start, followLinks: false);
    if (type == FileSystemEntityType.file) {
      yield File(_request.start);
      return;
    }
    if (type != FileSystemEntityType.directory) return;
    // Rules of the directories above count as well.
    final above = <(String, IgnoreFile)>[];
    var directory = _request.root;
    for (final part in ['', ...p.posix.split(_relative(_request.start))]) {
      if (part == '.') continue;
      directory = p.posix.join(directory, part);
      if (directory == _request.start) break;
      final rules = _rulesIn(directory);
      if (rules != null) above.add((directory, rules));
    }
    yield* _walkDirectory(Directory(_request.start), above, 0);
  }

  Iterable<File> _walkDirectory(
    Directory directory,
    List<(String, IgnoreFile)> inherited,
    int depth,
  ) sync* {
    if (depth > 64) return;
    final List<FileSystemEntity> entries;
    try {
      entries = directory.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return; // Not readable, or deleted meanwhile.
    }
    final own = _rulesIn(directory.path);
    final rules = own == null
        ? inherited
        : [...inherited, (directory.path, own)];
    final directories = <Directory>[];
    for (final entry in entries) {
      if (_isOver) {
        _isPartial = true;
        return;
      }
      final isDirectory = entry is Directory;
      if (_alwaysSkipped.contains(p.posix.basename(entry.path)) ||
          _isIgnored(entry.path, rules, isDirectory: isDirectory)) {
        continue;
      }
      if (isDirectory) {
        directories.add(entry);
      } else if (entry is File) {
        _seen++;
        yield entry;
      }
    }
    for (final child in directories) {
      yield* _walkDirectory(child, rules, depth + 1);
    }
  }

  static bool _isIgnored(
    String path,
    List<(String, IgnoreFile)> rules, {
    required bool isDirectory,
  }) {
    // The nearest file that mentions the path decides.
    for (final (directory, file) in rules.reversed) {
      final verdict = file.ignores(
        p.posix.relative(path, from: directory),
        isDirectory: isDirectory,
      );
      if (verdict != null) return verdict;
    }
    return false;
  }

  static IgnoreFile? _rulesIn(String directory) {
    final file = File(p.posix.join(directory, '.gitignore'));
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    try {
      final rules = IgnoreFile.parse(
        utf8.decode(file.readAsBytesSync(), allowMalformed: true),
      );
      return rules.isEmpty ? null : rules;
    } on FileSystemException {
      return null;
    }
  }
}
