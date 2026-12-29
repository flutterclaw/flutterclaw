import 'package:fc_core/fc_core.dart';

/// Splits a command into its words as a shell does, with quotes and
/// backslashes. Null when it is more than one command or when a quote is left
/// open. Nothing is replaced: `$NAME` stays as it is.
List<String>? splitCommand(String line) {
  final words = <String>[];
  final word = StringBuffer();
  var isInWord = false;
  void end() {
    if (isInWord) words.add('$word');
    word.clear();
    isInWord = false;
  }

  for (var i = 0; i < line.length; i++) {
    final sign = line[i];
    switch (sign) {
      case ' ' || '\t' || '\n' || '\r':
        end();
      case "'":
        final close = line.indexOf("'", i + 1);
        if (close < 0) return null;
        word.write(line.substring(i + 1, close));
        isInWord = true;
        i = close;
      case '"':
        isInWord = true;
        for (i++; ; i++) {
          if (i >= line.length) return null;
          if (line[i] == '"') break;
          final isEscaped =
              line[i] == r'\' &&
              i + 1 < line.length &&
              '"\\\$`\n'.contains(line[i + 1]);
          if (isEscaped) i++;
          word.write(line[i]);
        }
      case r'\':
        if (++i >= line.length) return null;
        // A line that goes on in the next one.
        if (line[i] == '\n') continue;
        word.write(line[i]);
        isInWord = true;
      // What a page writes where the reader has to put something.
      case '<' when _placeholder.matchAsPrefix(line, i) != null:
        final example = _placeholder.matchAsPrefix(line, i)!;
        word.write(example[0]);
        isInWord = true;
        i = example.end - 1;
      case '|' || ';' || '&' || '<' || '>' || '`':
        return null;
      default:
        word.write(sign);
        isInWord = true;
    }
  }
  end();
  return words;
}

final RegExp _placeholder = RegExp(r'<[A-Za-z](?:[^<>\n]*[^<>\s])?>(?=\s|$)');

/// Whether [value] is what a page writes where the reader has to put a value of
/// their own.
bool isExampleValue(String value) => _example.hasMatch(value.trim());

final RegExp _example = RegExp(
  r'^$|^\$\{.*\}$|^\$\w+$|^<.*>$|^\[.*\]$|^\{\{.*\}\}$|\byour[-_ ]|^your\w+$|'
  r'[-_ ]here$|^(?:\w{1,6}[-_])?x{3,}$|^\W*\.{3}$|\.{3}$|^\*+$',
  caseSensitive: false,
);

final RegExp _reference = RegExp(
  r'\$\{(?:input:|env:)?([A-Za-z_][A-Za-z0-9_-]*)(?::-?[^}]*)?\}',
);

final RegExp _secretOption = RegExp(
  r'^--?((?:[a-z0-9]+[-_])*(?:key|token|secret|password|pat))(?:=(.*))?$',
  caseSensitive: false,
);

String _variableOf(String name) => name.replaceAll('-', '_').toUpperCase();

/// Moves what looks like a secret out of [arguments] into variables, because
/// arguments are part of the configuration. References of other programs, such
/// as `${input:token}`, become references to a variable as well.
///
/// The values have an empty text for what still has to be filled in.
({List<String> arguments, Map<String, String> values}) withoutSecrets(
  List<String> arguments,
  Map<String, String> given,
) {
  final values = {...given};
  String keep(String name, String value) {
    var free = name;
    for (var n = 2; values.containsKey(free) && values[free] != value; n++) {
      free = '${name}_$n';
    }
    values[free] = value;
    return '\${$free}';
  }

  final clean = <String>[];
  // The option before, when what follows is its secret.
  String? awaited;
  for (final argument in arguments) {
    final option = _secretOption.firstMatch(argument);
    final name = awaited;
    awaited = null;
    if (option case final match? when match[2] == null) {
      awaited = _variableOf(match[1]!);
      clean.add(argument);
    } else if (_reference.hasMatch(argument)) {
      clean.add(
        argument.replaceAllMapped(_reference, (match) {
          final known = match[1]!;
          if (given.containsKey(known)) return '\${$known}';
          final variable = _variableOf(known);
          values.putIfAbsent(variable, () => '');
          return '\${$variable}';
        }),
      );
    } else if (option case final match?) {
      final text = argument.substring(0, argument.indexOf('=') + 1);
      clean.add('$text${keep(_variableOf(match[1]!), match[2]!)}');
    } else if (name != null && !argument.startsWith('-')) {
      clean.add(keep(name, argument));
    } else if (redactSecrets(argument) != argument) {
      clean.add(keep('SECRET', argument));
    } else {
      clean.add(argument);
    }
  }
  return (arguments: clean, values: values);
}
