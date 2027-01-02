import 'package:fc_llm/fc_llm.dart';

/// Without a heading, only the length tells a summary from a polite question.
const int _minPlain = 400;

/// The headings that an answer needs which was cut off: with fewer, most of the
/// summary is missing.
const int _minCutOff = 4;

final RegExp _asAsked = RegExp(r'^## ', multiLine: true);
final RegExp _heading = RegExp(r'^ {0,3}#{1,6}[ \t]+(\S.*)$');
final RegExp _boldLine = RegExp(r'^ {0,3}\*\*([^*]+?):?\*\*:?[ \t]*$');
final RegExp _fence = RegExp(r'^ {0,3}(```|~~~)');

/// The summary in [answer], or null when it is a refusal, a chat reply or only
/// repeats itself.
///
/// Small models write their headings in other ways than they were asked to. They
/// become second level headings, which the next summary goes by.
String? readSummary(LlmCompleted answer) {
  if (answer.isLoop) return null;
  final text = answer.message.text.trim();
  final summary = _asAsked.hasMatch(text)
      ? text
      : _withHeadings(text, _heading) ?? _withHeadings(text, _boldLine) ?? text;
  final headings = _asAsked.allMatches(summary).length;
  final isSummary = answer.finish == LlmFinish.length
      ? headings >= _minCutOff
      : headings > 0 || summary.length >= _minPlain;
  return isSummary ? summary : null;
}

/// [text] with the lines that match [style] as headings; null without any.
String? _withHeadings(String text, RegExp style) {
  var isCode = false;
  var count = 0;
  final lines = text.split('\n');
  for (final (index, line) in lines.indexed) {
    if (_fence.hasMatch(line)) {
      isCode = !isCode;
    } else if (!isCode) {
      final match = style.firstMatch(line);
      if (match == null) continue;
      count++;
      lines[index] = '## ${match[1]!.trim()}';
    }
  }
  return count == 0 ? null : lines.join('\n');
}
