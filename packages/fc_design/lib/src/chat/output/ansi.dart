import 'package:flutter/foundation.dart';

/// How a piece of terminal output looks. Colors are indexes from 0 to 255, or
/// `0xFFRRGGBB`; null is the color of the text or of the ground.
@immutable
final class AnsiStyle {
  const AnsiStyle({
    this.ink,
    this.ground,
    this.bold = false,
    this.faint = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.inverse = false,
  });

  static const plain = AnsiStyle();

  final int? ink;
  final int? ground;
  final bool bold;
  final bool faint;
  final bool italic;
  final bool underline;
  final bool strike;
  final bool inverse;

  AnsiStyle _with({
    int? Function()? ink,
    int? Function()? ground,
    bool? bold,
    bool? faint,
    bool? italic,
    bool? underline,
    bool? strike,
    bool? inverse,
  }) => AnsiStyle(
    ink: ink == null ? this.ink : ink(),
    ground: ground == null ? this.ground : ground(),
    bold: bold ?? this.bold,
    faint: faint ?? this.faint,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strike: strike ?? this.strike,
    inverse: inverse ?? this.inverse,
  );

  /// This style after a "select graphic rendition" sequence.
  AnsiStyle after(List<int> codes) {
    var style = this;
    for (var i = 0; i < codes.length; i++) {
      final code = codes[i];
      switch (code) {
        case 0:
          style = plain;
        case 1:
          style = style._with(bold: true);
        case 2:
          style = style._with(faint: true);
        case 3:
          style = style._with(italic: true);
        case 4:
          style = style._with(underline: true);
        case 7:
          style = style._with(inverse: true);
        case 9:
          style = style._with(strike: true);
        case 21 || 22:
          style = style._with(bold: false, faint: false);
        case 23:
          style = style._with(italic: false);
        case 24:
          style = style._with(underline: false);
        case 27:
          style = style._with(inverse: false);
        case 29:
          style = style._with(strike: false);
        case >= 30 && <= 37:
          style = style._with(ink: () => code - 30);
        case >= 90 && <= 97:
          style = style._with(ink: () => code - 82);
        case 39:
          style = style._with(ink: () => null);
        case >= 40 && <= 47:
          style = style._with(ground: () => code - 40);
        case >= 100 && <= 107:
          style = style._with(ground: () => code - 92);
        case 49:
          style = style._with(ground: () => null);
        case 38 || 48:
          final (color, used) = _wide(codes, i + 1);
          i += used;
          if (color == null) continue;
          style = code == 38
              ? style._with(ink: () => color)
              : style._with(ground: () => color);
      }
    }
    return style;
  }

  static (int?, int) _wide(List<int> codes, int at) {
    if (at >= codes.length) return (null, 0);
    if (codes[at] == 5 && at + 1 < codes.length) {
      return (codes[at + 1].clamp(0, 255), 2);
    }
    if (codes[at] == 2 && at + 3 < codes.length) {
      final [r, g, b] = [
        for (var i = 1; i <= 3; i++) codes[at + i].clamp(0, 255),
      ];
      return (0xFF000000 | r << 16 | g << 8 | b, 4);
    }
    return (null, codes.length - at);
  }

  @override
  bool operator ==(Object other) =>
      other is AnsiStyle &&
      other.ink == ink &&
      other.ground == ground &&
      other.bold == bold &&
      other.faint == faint &&
      other.italic == italic &&
      other.underline == underline &&
      other.strike == strike &&
      other.inverse == inverse;

  @override
  int get hashCode =>
      Object.hash(ink, ground, bold, faint, italic, underline, strike, inverse);
}

typedef AnsiPiece = ({String text, AnsiStyle style});

/// Reads what a program wrote to a terminal: keeps colors and weight, applies
/// carriage returns and backspaces the way a terminal shows them, and drops every
/// other control sequence.
final class AnsiReader {
  static final _sequence = RegExp(
    // Colors and cursor; titles and links; other escapes; control characters.
    '\x1B\\[([0-9;:?<=>]*)[ -/]*([@-~])'
    '|\x1B[\\]P_^X][^\x07\x1B]*(?:\x07|\x1B\\\\|\$)'
    '|\x1B[ -/]*[0-~]?'
    '|[\x00-\x08\x0B-\x0D\x0E-\x1A\x1C-\x1F\x7F]',
  );

  var _style = AnsiStyle.plain;

  /// The pieces of the next line.
  List<AnsiPiece> line(String text) {
    if (!text.contains(_sequence)) {
      return text.isEmpty ? const [] : [(text: text, style: _style)];
    }
    // One entry per column, because later text can replace earlier text.
    final columns = <(String, AnsiStyle)>[];
    var at = 0;
    void write(String text) {
      for (final char in text.runes) {
        final cell = (String.fromCharCode(char), _style);
        at < columns.length ? columns[at] = cell : columns.add(cell);
        at++;
      }
    }

    var from = 0;
    for (final match in _sequence.allMatches(text)) {
      write(text.substring(from, match.start));
      from = match.end;
      switch (match[0]!) {
        case '\r':
          at = 0;
        case '\b':
          if (at > 0) at--;
        case _ when match[2] == 'm':
          _style = _style.after([
            for (final code in match[1]!.split(RegExp('[;:]')))
              int.tryParse(code) ?? 0,
          ]);
        case _ when match[2] == 'K':
          // Erases the line, from here or all of it.
          if (match[1] == '2') {
            columns.clear();
            at = 0;
          } else if (at < columns.length) {
            columns.removeRange(at, columns.length);
          }
      }
    }
    write(text.substring(from));

    final pieces = <AnsiPiece>[];
    final run = StringBuffer();
    for (final (index, (char, style)) in columns.indexed) {
      run.write(char);
      if (index + 1 == columns.length || columns[index + 1].$2 != style) {
        pieces.add((text: run.toString(), style: style));
        run.clear();
      }
    }
    return pieces;
  }

  /// [text] without anything that is not text.
  static String plain(String text) {
    final reader = AnsiReader();
    return [
      for (final line in lines(text))
        reader.line(line).map((piece) => piece.text).join(),
    ].join('\n');
  }

  /// The lines of [text], without the empty one after a last line break.
  static List<String> lines(String text) {
    final lines = text.split(RegExp('\r?\n'));
    if (lines.length > 1 && lines.last.isEmpty) lines.removeLast();
    return lines;
  }
}
