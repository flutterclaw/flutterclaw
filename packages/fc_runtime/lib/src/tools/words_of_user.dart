import '../api/tool.dart';
import '../kernel/kernel.dart';

/// Finds what the user wrote in a conversation, so that an agent can use a
/// password in a message without repeating it.
final class WordsOfUser {
  const WordsOfUser(this._kernel);

  final Kernel _kernel;

  /// Longer ones are no password.
  static const int _most = 200;

  /// The words behind [after] in the last message of the user that has them, up
  /// to [before] or, without it, up to the next blank. Quotes around them are
  /// left out. Null when there are none.
  String? find(ToolContext context, {required String after, String? before}) {
    final own = context.sessionId;
    if (own == null || after.trim().isEmpty) return null;
    final id = _kernel.store.subagents.ofSession(own)?.parentSessionId ?? own;
    final said = _kernel.store.transcript.lastSaid(id, after.trim());
    if (said == null) return null;
    final begin = said.toLowerCase().lastIndexOf(after.trim().toLowerCase());
    if (begin < 0) return null;
    final rest = said
        .substring(begin + after.trim().length)
        .replaceFirst(RegExp(r'^[\s:=]+'), '');
    final String words;
    if (before != null && before.trim().isNotEmpty) {
      final end = rest.toLowerCase().indexOf(before.trim().toLowerCase());
      if (end < 0) return null;
      words = rest.substring(0, end).trim();
    } else if (_quoted.firstMatch(rest) case final match?) {
      words = match[2]!;
    } else {
      // A comma or a dot there belongs to the sentence.
      words = rest
          .split(RegExp(r'\s'))
          .first
          .replaceFirst(RegExp(r'[,.;]$'), '');
    }
    return words.isEmpty || words.length > _most ? null : words;
  }

  static final RegExp _quoted = RegExp('^(["\'`“„«])([^"\'`”“»\n]+)["\'`”“»]');
}
