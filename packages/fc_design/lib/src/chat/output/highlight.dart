import 'package:flutter/widgets.dart';

import '../../foundation/colors.dart';
import '../../foundation/palette.dart';
import 'languages.dart';

/// What a piece of code is, as far as its color is concerned.
enum CodeToken { comment, string, number, keyword, type, call, added, removed }

/// A colored piece of a line. What no piece covers is plain.
typedef CodePiece = ({int start, int end, CodeToken token});

/// Colors code line by line. The only thing that goes from one line to the next is
/// [state], so that a line that is complete is never looked at again.
final class CodeLexer {
  CodeLexer(this.language, {this.state = 0});

  final CodeLanguage language;

  /// 0 between tokens, 1 inside of a comment, and from 2 on inside of the long
  /// text with that index in [CodeLanguage.longQuotes].
  int state;

  static final _number = RegExp(
    r'(?:0[xXbBoO][\da-fA-F_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)'
    r'[a-zA-Z%]*',
  );
  static final _word = RegExp(r'[\p{L}_$@][\p{L}\p{N}_$]*\??', unicode: true);
  static final _key = RegExp(
    r'^\s*(?:- )*\s*([\w.\-/ ]+?|"[^"]*")\s*[:=](?=\s|$)',
  );

  List<CodePiece> line(String text) {
    final pieces = <CodePiece>[];
    void add(int start, int end, CodeToken token) {
      if (end > start) pieces.add((start: start, end: end, token: token));
    }

    if (language.style == CodeStyle.patch) {
      final token = switch (text) {
        _ when text.startsWith('+++') || text.startsWith('---') =>
          CodeToken.comment,
        _ when text.startsWith('+') => CodeToken.added,
        _ when text.startsWith('-') => CodeToken.removed,
        _ when text.startsWith('@@') => CodeToken.type,
        _ => null,
      };
      if (token != null) add(0, text.length, token);
      return pieces;
    }

    var i = 0;
    if (state != 0) {
      final comment = state == 1;
      final end = comment
          ? language.blockComment!.$2
          : language.longQuotes[state - 2];
      final close = text.indexOf(end);
      final stop = close < 0 ? text.length : close + end.length;
      add(0, stop, comment ? CodeToken.comment : CodeToken.string);
      if (close < 0) return pieces;
      state = 0;
      i = stop;
    }
    if (language.style == CodeStyle.data &&
        i == 0 &&
        language.label != 'JSON') {
      if (_key.firstMatch(text) case final match?) {
        final key = match[1]!;
        final start = text.indexOf(key);
        add(start, start + key.length, CodeToken.keyword);
        i = match.end;
      }
    }
    while (i < text.length) {
      final next = _next(text, i, add);
      assert(next > i, 'The lexer must move on');
      i = next;
    }
    return pieces;
  }

  int _next(String text, int i, void Function(int, int, CodeToken) add) {
    final char = text[i];
    if (char == ' ' || char == '\t') return i + 1;

    if (language.blockComment case (final open, final close)
        when text.startsWith(open, i)) {
      final end = text.indexOf(close, i + open.length);
      if (end < 0) state = 1;
      final stop = end < 0 ? text.length : end + close.length;
      add(i, stop, CodeToken.comment);
      return stop;
    }
    for (final mark in language.lineComments) {
      // "#" is also part of words in a shell.
      if (text.startsWith(mark, i) &&
          (mark != '#' || i == 0 || ' \t;'.contains(text[i - 1]))) {
        add(i, text.length, CodeToken.comment);
        return text.length;
      }
    }
    for (final (index, mark) in language.longQuotes.indexed) {
      if (!text.startsWith(mark, i)) continue;
      final end = text.indexOf(mark, i + mark.length);
      if (end < 0) state = index + 2;
      final stop = end < 0 ? text.length : end + mark.length;
      add(i, stop, CodeToken.string);
      return stop;
    }
    if (language.quotes.contains(char)) return _string(text, i, add);
    if (language.style == CodeStyle.markup) return _markup(text, i, add);

    final code = char.codeUnitAt(0);
    if (code >= 0x30 && code <= 0x39) {
      final end = _number.matchAsPrefix(text, i)!.end;
      add(i, end, CodeToken.number);
      return end;
    }
    if (language.style == CodeStyle.shell) {
      if (char == r'$') {
        final end = _word.matchAsPrefix(text, i + 1)?.end ?? i + 1;
        add(i, end, CodeToken.type);
        return end;
      }
      if (char == '-' && (i == 0 || text[i - 1] == ' ')) {
        final end = _endOfWord(text, i);
        add(i, end, CodeToken.number);
        return end;
      }
    }
    final word = _word.matchAsPrefix(text, i);
    if (word == null) return i + 1;
    return _addWord(text, word, add);
  }

  /// Returns where to go on: a command can be longer than a word, such as
  /// `git@host`, and pieces must not overlap.
  int _addWord(
    String text,
    Match match,
    void Function(int, int, CodeToken) add,
  ) {
    var name = match[0]!;
    var end = match.end;
    if (name.endsWith('?') && !language.keywordSet.contains(name)) {
      name = name.substring(0, name.length - 1);
      end--;
    }
    final known = language.ignoresCase ? name.toLowerCase() : name;
    final first = name.codeUnitAt(0);
    if (language.keywordSet.contains(known)) {
      add(match.start, end, CodeToken.keyword);
    } else if (name.startsWith('@') && name.length > 1) {
      add(match.start, end, CodeToken.type);
    } else if (language.style == CodeStyle.sheet) {
      if (end < text.length && text[end] == ':') {
        add(match.start, end, CodeToken.keyword);
      }
    } else if (language.style == CodeStyle.shell) {
      // The first word of a command.
      final before = text.substring(0, match.start).trimRight();
      if (before.isEmpty ||
          before == r'$' ||
          '|&;('.contains(before[before.length - 1])) {
        final stop = _endOfWord(text, match.start);
        add(match.start, stop, CodeToken.call);
        return stop;
      }
    } else if (language.style == CodeStyle.program) {
      if (language.capitalTypes && first >= 0x41 && first <= 0x5A) {
        add(match.start, end, CodeToken.type);
      } else if (end < text.length && text[end] == '(') {
        add(match.start, end, CodeToken.call);
      }
    }
    return match.end;
  }

  int _string(String text, int i, void Function(int, int, CodeToken) add) {
    final quote = text[i];
    var end = i + 1;
    while (end < text.length && text[end] != quote) {
      end += text[end] == r'\' ? 2 : 1;
    }
    end = end >= text.length ? text.length : end + 1;
    // The name of a value in JSON reads as a key, not as text.
    final isKey =
        language.style == CodeStyle.data &&
        end < text.length &&
        text.substring(end).trimLeft().startsWith(':');
    add(i, end, isKey ? CodeToken.keyword : CodeToken.string);
    return end;
  }

  int _markup(String text, int i, void Function(int, int, CodeToken) add) {
    final char = text[i];
    if (char == '<') {
      var end = i + 1;
      if (end < text.length && '/!?'.contains(text[end])) end++;
      while (end < text.length && !' \t>/'.contains(text[end])) {
        end++;
      }
      add(i, end, CodeToken.keyword);
      return end;
    }
    if (char == '>' || char == '/') {
      add(i, i + 1, CodeToken.keyword);
      return i + 1;
    }
    final word = _word.matchAsPrefix(text, i);
    if (word == null) return i + 1;
    var end = word.end;
    while (end < text.length && (text[end] == '-' || text[end] == ':')) {
      end = _word.matchAsPrefix(text, end + 1)?.end ?? end + 1;
    }
    if (end < text.length && text[end] == '=') add(i, end, CodeToken.type);
    return end;
  }

  static int _endOfWord(String text, int i) {
    var end = i + 1;
    while (end < text.length && !' \t=|;&)'.contains(text[end])) {
      end++;
    }
    return end;
  }
}

/// The colors of code. Taken from the hues of the agents, which are readable on
/// every surface, and quiet enough to let the words speak.
Color codeColor(CodeToken token, FcColors colors) => switch (token) {
  CodeToken.comment => colors.textSecondary,
  CodeToken.string => colors.hue(AgentHue.leaf).solid,
  CodeToken.number => colors.hue(AgentHue.tangerine).solid,
  CodeToken.keyword => colors.hue(AgentHue.orchid).solid,
  CodeToken.type => colors.hue(AgentHue.lagoon).solid,
  CodeToken.call => colors.hue(AgentHue.cobalt).solid,
  CodeToken.added => colors.tone(FcTone.success).ink,
  CodeToken.removed => colors.tone(FcTone.danger).ink,
};

/// [lines] as one text, colored if the language is known.
List<InlineSpan> highlightLines(
  List<String> lines,
  CodeLexer? lexer,
  FcColors colors,
) {
  if (lexer == null) return [TextSpan(text: lines.join('\n'))];
  final spans = <InlineSpan>[];
  final plain = StringBuffer();
  void flush() {
    if (plain.isEmpty) return;
    spans.add(TextSpan(text: plain.toString()));
    plain.clear();
  }

  for (final (index, line) in lines.indexed) {
    if (index > 0) plain.write('\n');
    var at = 0;
    for (final piece in lexer.line(line)) {
      plain.write(line.substring(at, piece.start));
      flush();
      spans.add(
        TextSpan(
          text: line.substring(piece.start, piece.end),
          style: TextStyle(
            color: codeColor(piece.token, colors),
            fontStyle: piece.token == CodeToken.comment
                ? FontStyle.italic
                : null,
          ),
        ),
      );
      at = piece.end;
    }
    plain.write(line.substring(at));
  }
  flush();
  return spans;
}
