import 'package:fc_runtime/fc_runtime.dart';

import 'past_message.dart';
import 'path_scrubber.dart';

/// Compares what a client says was said with what a session holds.
final class SameConversation {
  const SameConversation(this._runtime);

  final ClawRuntime _runtime;

  /// How well [session] fits [past], or null when it is another conversation.
  ///
  /// The questions have to be the same. Programs change the answers that they
  /// send back: they remove the reasoning, turn Markdown into HTML or keep only
  /// what had arrived when somebody pressed Stop. So an answer fits when one
  /// text is a part of the other, and the same text fits better.
  int? fit(SessionRecord session, List<PastMessage> past) {
    final id = _runtime.sessions.resolve(session.id);
    final messages = _runtime.sessions
        .messages(
          id,
          const MessageQuery(limit: 1000, roles: {'user', 'assistant'}),
        )
        .messages;
    final stored = _storedTurns(messages);
    final said = _saidTurns(past, stored);
    if (said.length != stored.length) return null;
    for (var i = 0; i < said.length; i++) {
      if (said[i].question != stored[i].question) return null;
    }
    if (_hasMoreToAnswer(id, messages)) return null;
    final scrub = PathScrubber(_runtime);
    var fit = 0;
    for (var i = 0; i < said.length; i++) {
      final answer = _fitOf(said[i].answers, [
        for (final text in stored[i].answers) scrub.text(text),
      ]);
      if (answer == null) return null;
      fit += answer;
    }
    return fit;
  }

  /// Whether somebody asked something that is not among [messages] yet. The
  /// client would have to know of it.
  bool _hasMoreToAnswer(String sessionId, List<MessageRecord> messages) {
    final pending = _runtime.sessions.snapshot(sessionId, messageLimit: 0);
    return pending.pending.any(
      (admission) =>
          !admission.isHidden &&
          !messages.any((it) => it.submissionId == admission.submissionId),
    );
  }

  /// The first turn has no question: it holds what came before the first one.
  static List<_Turn> _storedTurns(List<MessageRecord> messages) {
    final turns = [_Turn('')];
    for (final message in messages) {
      final kind = message.displayKind;
      if (message.role == 'user') {
        if (kind == null) turns.add(_Turn(PastMessage.asked(message.text)));
        // A client has also read the start of an answer that the user turned
        // away from.
      } else if ((kind == null || kind == 'redirected') &&
          message.text.trim().isNotEmpty) {
        turns.last.answers.add(message.text);
      }
    }
    return turns;
  }

  static List<_Turn> _saidTurns(List<PastMessage> past, List<_Turn> stored) {
    final turns = [_Turn('')];
    for (final message in past) {
      if (!message.isUser) {
        final answer = message.text;
        if (answer.trim().isNotEmpty) turns.last.answers.add(answer);
        continue;
      }
      final question = PastMessage.asked(message.text);
      // Only a picture is stored without words. A message with nothing at all
      // is not.
      final isNothing = question.isEmpty && message.images.isEmpty;
      final next = stored.elementAtOrNull(turns.length)?.question;
      if (isNothing && next != '') continue;
      turns.add(_Turn(question));
    }
    return turns;
  }

  static int? _fitOf(List<String> said, List<String> stored) {
    if (said.isEmpty || stored.isEmpty) return 0;
    final text = said.join('\n\n');
    // A stream brings all parts of an answer, and an answer in one piece only
    // the last.
    final all = stored.join('\n\n');
    if (text == all || text == stored.last) return 2;
    final mine = lettersOf(text);
    final whole = lettersOf(all);
    if (mine.isEmpty || whole.isEmpty) return 0;
    final last = lettersOf(stored.last);
    if (mine == whole || mine == last) return 2;
    return _isPart(mine, whole) || _isPart(mine, last) ? 1 : null;
  }

  /// Shorter words in the middle of a text are there by chance: "no" is a part
  /// of "I do not know".
  static const int _fewLetters = 16;

  static bool _isPart(String one, String other) {
    final (short, long) = one.length < other.length
        ? (one, other)
        : (other, one);
    if (short.isEmpty) return false;
    return long.startsWith(short) ||
        long.endsWith(short) ||
        short.length >= _fewLetters && long.contains(short);
  }
}

final class _Turn {
  _Turn(this.question);

  final String question;
  final List<String> answers = [];
}

/// The letters and digits of an answer, without what programs add to it and
/// without what gets lost when Markdown becomes HTML.
String lettersOf(String answer) {
  var text = answer;
  for (final tag in const ['details', 'think', 'thinking', 'reasoning']) {
    text = _without(tag, text);
  }
  for (final pattern in _dressing) {
    text = text.replaceAll(pattern, ' ');
  }
  return text.replaceAll(_noLetters, '').toLowerCase();
}

final List<RegExp> _dressing = [
  // Pictures, the addresses of links, the language of a block of code.
  RegExp(r'!\[[^\[\]]*\]\([^()]*\)'),
  RegExp(RegExp.escape(PastMessage.picture)),
  RegExp(r'(?<=\])\([^()]*\)'),
  RegExp(r'^[ \t]*(```|~~~)[^`\n]*$', multiLine: true),
  // The numbers of a list.
  RegExp(r'^[ \t]*\d{1,3}[.)][ \t]', multiLine: true),
  RegExp('</?[a-zA-Z][^<>]*>'),
  RegExp('&#?[a-zA-Z0-9]{1,10};'),
];

final RegExp _noLetters = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// [text] without the elements called [tag]. Searching for the end by hand
/// takes one pass, also when a text has many beginnings and no end.
String _without(String tag, String text) {
  final opening = RegExp('<$tag\\b[^<>]*>', caseSensitive: false);
  final closing = '</$tag>';
  final rest = StringBuffer();
  var at = 0;
  for (final match in opening.allMatches(text)) {
    if (match.start < at) continue;
    final end = text.indexOf(closing, match.end);
    if (end < 0) break;
    rest.write(text.substring(at, match.start));
    at = end + closing.length;
  }
  return at == 0 ? text : '$rest${text.substring(at)}';
}
