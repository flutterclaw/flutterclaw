import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../text_window.dart';

/// Output of a command, ready for the model.
final class TerminalText {
  const TerminalText(this.text, {this.wasCut = false});

  final String text;

  /// Something is missing in [text] that the full output has.
  final bool wasCut;
}

const int maxOutputChars = 50000;
const int maxOutputLines = 2000;

/// Stands below an output with a hole: an agent that saves what it has read would
/// write the hole over the secret of the user.
const String hiddenNote =
    '[Values shown as [redacted] were hidden. Do not write them into a file; '
    'change the file with patch or sed.]';

/// Whether [output], which [plainOutput] made, has values that were hidden.
bool hasHidden(String output) => output.contains('[redacted]');

/// Decodes output and removes what only a screen needs: colors, cursor
/// movements, and the earlier states of progress bars.
String plainOutput(List<int> bytes) {
  final text = utf8
      .decode(bytes, allowMalformed: true)
      .replaceAll(_escapes, '')
      .replaceAll('\r\n', '\n');
  final out = StringBuffer();
  var isFirst = true;
  for (final line in text.split('\n')) {
    if (!isFirst) out.write('\n');
    isFirst = false;
    // A carriage return goes back to the start of the line and writes over it.
    final at = line.lastIndexOf('\r', line.isEmpty ? 0 : line.length - 1);
    out.write(
      at < 0 || at == line.length - 1
          ? line.replaceAll('\r', '')
          : line.substring(at + 1),
    );
  }
  return redactForReading(out.toString().replaceAll(_controls, ''));
}

/// CSI and OSC sequences, and single escapes.
final RegExp _escapes = RegExp(
  '\u001b(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u0007\u001b]*(?:\u0007|\u001b\\\\)'
  '|[PX^_][^\u001b]*\u001b\\\\|[@-Z\\\\-_])',
);
final RegExp _controls = RegExp('[\u0000-\u0008\u000b\u000c\u000e-\u001f]');

/// Keeps the beginning and the end of long output.
TerminalText fitOutput(String output, {int maxChars = maxOutputChars}) {
  var wasCut = false;
  var lines = [
    for (final line in output.split('\n'))
      if (line.length <= maxLineLength)
        line
      else
        () {
          wasCut = true;
          return '${safeHead(line, maxLineLength)}… '
              '[${line.length - maxLineLength} more characters]';
        }(),
  ];
  if (lines.length > maxOutputLines) {
    wasCut = true;
    const head = maxOutputLines * 2 ~/ 5;
    const tail = maxOutputLines - head;
    lines = [
      ...lines.take(head),
      '',
      '[… ${lines.length - maxOutputLines} lines left out …]',
      '',
      ...lines.skip(lines.length - tail),
    ];
  }
  final text = lines.join('\n');
  if (text.length <= maxChars) return TerminalText(text, wasCut: wasCut);
  return TerminalText(middleCut(text, maxChars, headShare: 0.4), wasCut: true);
}
