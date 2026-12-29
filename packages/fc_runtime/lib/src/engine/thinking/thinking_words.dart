import 'thinking_patterns.dart';

/// How long somebody asked to think over an answer, in the words of their
/// message.
enum ThinkingAsked {
  /// "Don't think".
  none,

  /// "Think harder".
  harder,

  /// "Ultrathink".
  hardest,
}

/// What [message] says about thinking, in the languages of the app. Null when
/// it says nothing: a sentence that only speaks of thinking is no request.
ThinkingAsked? thinkingAsked(String message) {
  final text = _plain(message);
  if (text.isEmpty) return null;
  // "Don't think" holds "think", so it is looked for first.
  if (dontThinkPattern.hasMatch(text)) return ThinkingAsked.none;
  if (ultrathinkPattern.hasMatch(text)) return ThinkingAsked.hardest;
  return thinkHarderPatterns.any((pattern) => pattern.hasMatch(text))
      ? ThinkingAsked.harder
      : null;
}

/// Code, quotes and passed-on lines are not what somebody asks for.
final RegExp _quoted = RegExp(
  r'```.*?(```|$)|`[^`\n]*`|^\s*>.*$|"[^"\n]*"|“[^”\n]*”|„[^“”\n]*[“”]|'
  '«[^»\n]*»|「[^」\n]*」|『[^』\n]*』',
  multiLine: true,
  dotAll: false,
);
final RegExp _fence = RegExp(r'```.*?(```|$)', dotAll: true);

/// Marks above and below Arabic letters.
final RegExp _arabicMarks = RegExp('[\u064B-\u065F\u0670\u0640]');
final RegExp _alef = RegExp('[\u0622\u0623\u0625]');

String _plain(String message) => message
    .replaceAll(_fence, ' ')
    .replaceAll(_quoted, ' ')
    .toLowerCase()
    // What the Turkish capital İ leaves behind.
    .replaceAll('\u0307', '')
    .replaceAll('’', "'")
    .replaceAll('ё', 'е')
    .replaceAll(_arabicMarks, '')
    .replaceAll(_alef, '\u0627')
    .trim();
