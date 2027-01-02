import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../../services/skills/skill_copies.dart';
import '../killable_work.dart';
import '../text_window.dart';
import 'gitignore.dart';
import 'search_pattern.dart';
import 'text_lines.dart';

export 'text_lines.dart' show NoLines;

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
    this.hint,
    this.skipped = const [],
  });

  /// Rows to show, already cut to offset and limit.
  final List<String> lines;

  /// Matches that were found, of which [lines] shows some.
  final int total;

  /// The search stopped at a limit, so there may be more.
  final bool isPartial;

  /// Why nothing could be searched, such as an invalid pattern.
  final String? problem;

  /// What a pattern that found nothing would have found if it were written in
  /// another way.
  final String? hint;

  /// Files whose text was not searched.
  final List<SkippedFile> skipped;
}

typedef SkippedFile = ({String path, NoLines reason, int size});

/// Searches in an isolate of its own, so that neither a large workspace nor a
/// pattern that backtracks for ever holds up the app. It is killed when
/// [cancel] fires or [SearchRequest.maxTime] has passed twice.
Future<SearchResult> searchFiles(
  SearchRequest request, {
  required CancelToken cancel,
}) async {
  try {
    return await runKillable(
      searchFilesSync,
      request,
      cancel: cancel,
      timeLimit: request.maxTime * 2,
    );
  } on TimeoutException {
    return const SearchResult(
      lines: [],
      total: 0,
      problem:
          'The search took too long. Use a simpler pattern or a smaller '
          'directory.',
    );
  } on IsolateWorkFailed {
    return const SearchResult(
      lines: [],
      total: 0,
      problem: 'The search failed.',
    );
  }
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
          'The pattern is not a valid regular expression: ${error.message}',
    );
  }
}

final class _Search {
  _Search(this._request);

  static const int _maxLineLength = 400;

  /// Never searched, ignored by Git or not.
  static const Set<String> _alwaysSkipped = {'.git', '.trash', '.DS_Store'};

  /// The copies of skills, which only hide what belongs to the user.
  late final String _skills = p.posix.join(
    _request.root,
    SkillCopies.folderName,
  );

  final SearchRequest _request;
  final Stopwatch _watch = Stopwatch()..start();
  int _seen = 0;
  bool _isPartial = false;
  final List<SkippedFile> _skipped = [];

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
    final pattern = searchPattern(_request.pattern);
    final guesses = PatternGuesses(_request.pattern, pattern);
    final rows = <String>[];
    var total = 0;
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
      final hits = _hitsIn(
        file,
        path,
        pattern,
        rows: rows,
        before: total,
        guesses: total == 0 ? guesses : null,
      );
      if (hits == 0) continue;
      switch (_request.output) {
        case SearchOutput.files:
          total++;
          rows.add(path);
        case SearchOutput.count:
          total++;
          rows.add('$path: $hits');
        case SearchOutput.content:
          total += hits;
      }
      if (total > _wanted + 5000) {
        _isPartial = true;
        break;
      }
    }
    final isPaged = _request.output != SearchOutput.content;
    return SearchResult(
      lines: isPaged
          ? rows.skip(_request.offset).take(_request.limit).toList()
          : rows,
      total: total,
      isPartial: _isPartial,
      hint: total == 0 ? guesses.hint : null,
      skipped: _skipped,
    );
  }

  int get _wanted => _request.offset + _request.limit;

  /// Counts the lines of [file] that match, and adds those on the wanted page to
  /// [rows] with the lines around them. [before] is how many others had.
  int _hitsIn(
    File file,
    String path,
    RegExp pattern, {
    required List<String> rows,
    required int before,
    required PatternGuesses? guesses,
  }) {
    final TextLines text;
    try {
      text = TextLines.open(file);
    } on NoLinesException catch (error) {
      _skipped.add((path: path, reason: error.reason, size: error.size));
      return 0;
    }
    final isShowing = _request.output == SearchOutput.content;
    // The last lines that were not shown, for a hit that may follow.
    final earlier = ListQueue<String>();
    var hits = 0;
    var number = 0;
    var lastShown = 0;
    var toShow = 0;
    try {
      for (var piece = text.next(); piece != null; piece = text.next()) {
        for (final line in piece) {
          if (number % 1000 == 999 && _watch.elapsed > _request.maxTime) {
            _isPartial = true;
            return hits;
          }
          number++;
          final isHit = pattern.hasMatch(line);
          if (isHit) {
            hits++;
            if (_request.output == SearchOutput.files) return hits;
          } else if (hits == 0) {
            guesses?.look(line, path);
          }
          if (!isShowing) continue;
          final order = before + hits - 1;
          if (isHit && order >= _request.offset && order < _wanted) {
            if (_request.context > 0 &&
                rows.isNotEmpty &&
                number - earlier.length > lastShown + 1) {
              rows.add('--');
            }
            rows.addAll(earlier);
            earlier.clear();
            toShow = _request.context + 1;
          }
          if (toShow == 0 && _request.context == 0) continue;
          final row = isHit
              ? '$path:$number:${_shortened(line, pattern)}'
              : '$path-$number-${_shortened(line, null)}';
          if (toShow > 0) {
            rows.add(row);
            lastShown = number;
            toShow--;
          } else {
            earlier.addLast(row);
            if (earlier.length > _request.context) earlier.removeFirst();
          }
        }
      }
    } on FileSystemException {
      // Deleted meanwhile. What was found until then was there.
      _skipped.add((path: path, reason: NoLines.unreadable, size: 0));
    } finally {
      text.close();
    }
    return hits;
  }

  /// [line], or of a long one the part around the first match of [pattern].
  static String _shortened(String line, RegExp? pattern) {
    if (line.length <= _maxLineLength) return line;
    final at = pattern?.firstMatch(line)?.start ?? 0;
    final from = (at - _maxLineLength ~/ 4).clamp(
      0,
      line.length - _maxLineLength,
    );
    final text = safeHead(safeTail(line, line.length - from), _maxLineLength);
    return [
      if (from > 0) '…',
      text,
      if (from + _maxLineLength < line.length) '…',
      if (from > 0) ' [match at column ${at + 1}]',
    ].join();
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
          entry.path == _skills ||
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
