import 'package:fc_core/fc_core.dart' show revealed;

/// A program of somebody else, so that nothing in it is out of sight.
///
/// Like [revealed], but a line keeps the room it begins with, without which
/// nobody can read a program, unless that is wide enough to push the rest of the
/// line away.
String revealedCode(String text) =>
    [for (final line in text.replaceAll('\r\n', '\n').split('\n')) _line(line)]
        .join('\n');

final RegExp _indent = RegExp(r'^[ \t]{1,40}(?![ \t])');

String _line(String line) {
  final indent = _indent.firstMatch(line)?[0] ?? '';
  return indent.replaceAll('\t', '  ') +
      revealed(line.substring(indent.length));
}
