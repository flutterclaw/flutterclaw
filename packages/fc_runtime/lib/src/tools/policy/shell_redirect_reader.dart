import 'shell_syntax.dart';
import 'shell_word_reader.dart';

/// A here-document, whose text is only known once its line has ended.
final class Heredoc {
  Heredoc(this.delimiter, {required this.isLiteral, required this.stripsTabs});

  final String delimiter;
  final bool isLiteral;
  final bool stripsTabs;
  String body = '';
}

/// Reads redirections and here-documents.
abstract base class ShellRedirectReader extends ShellWordReader {
  ShellRedirectReader(super.source, super.variables, super.depth);

  final List<Heredoc> _pending = [];

  String redirectOperator() {
    for (final operator in const [
      '<<<', '<<-', '<<', '<&', '<>', '<', //
      '>>', '>&', '>|', '>',
    ]) {
      if (source.startsWith(operator, position)) {
        position += operator.length;
        return operator;
      }
    }
    throw const ShellSyntaxException('a redirection is not understood');
  }

  String redirectTarget() {
    while (peek() == ' ' || peek() == '\t') {
      position++;
    }
    final char = peek();
    if ((char == '<' || char == '>') && peek(1) == '(') {
      // `< <(…)`: the file stands for a command.
      position += 2;
      readCommands(')');
      return '$unknownText$char(';
    }
    if (char == null || '\n;|&()<>'.contains(char)) {
      if (char == '&' || char == '(') return unknownText;
      throw const ShellSyntaxException('a redirection has no target');
    }
    return word().join(' ');
  }

  Heredoc heredocStart({required bool stripsTabs}) {
    while (peek() == ' ' || peek() == '\t') {
      position++;
    }
    final start = position;
    final delimiter = word().join(' ');
    if (delimiter.isEmpty || delimiter.contains(unknownText)) {
      throw const ShellSyntaxException('a here-document has no fixed end');
    }
    final heredoc = Heredoc(
      delimiter,
      isLiteral: source
          .substring(start, position)
          .contains(RegExp(r'''['"\\]''')),
      stripsTabs: stripsTabs,
    );
    _pending.add(heredoc);
    return heredoc;
  }

  void readHeredocs() {
    for (final heredoc in _pending) {
      final body = StringBuffer();
      while (position < source.length) {
        var end = source.indexOf('\n', position);
        if (end < 0) end = source.length;
        var line = source.substring(position, end);
        position = end < source.length ? end + 1 : end;
        if (heredoc.stripsTabs) line = line.replaceFirst(RegExp(r'^\t+'), '');
        if (line == heredoc.delimiter) break;
        body.writeln(line);
      }
      heredoc.body = heredoc.isLiteral
          ? body.toString()
          : expandQuoted(body.toString());
    }
    _pending.clear();
  }
}

/// A command whose input is read after the command itself.
final class LateInputCall extends ShellCall {
  LateInputCall({
    required super.words,
    required super.redirects,
    required this.readInput,
    super.pipedFrom,
    super.isUnsure,
  });

  final String? Function() readInput;

  @override
  String? get input => readInput();
}
