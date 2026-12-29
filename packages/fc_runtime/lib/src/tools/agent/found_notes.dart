import '../../api/agent.dart';
import '../../services/memory/notes_search.dart';
import '../../services/memory/older_notes.dart';
import '../text_window.dart';

/// What the older notes of [agent] say about [query], one entry for each file, for
/// the result of `session_search`: a model that is asked about the past looks
/// there. [sort] is `newest`, `oldest` or null for the best first.
List<String> foundNotes(
  AgentProfile agent,
  String query, {
  required int limit,
  required bool isNothingElseFound,
  DateTime? after,
  DateTime? before,
  String? sort,
}) {
  var found = searchNotes(
    OlderNotes(agent.workspace),
    query,
    after: after,
    before: before,
  );
  final whole = [
    for (final match in found)
      if (match.isWhole) match,
  ];
  // A place with only some of the words is better than none.
  if (whole.isNotEmpty || !isNothingElseFound) found = whole;
  switch (sort) {
    case 'newest':
      found.sort((a, b) => dayOf(b.file).compareTo(dayOf(a.file)));
    case 'oldest':
      found.sort((a, b) => dayOf(a.file).compareTo(dayOf(b.file)));
  }
  return [
    for (final (:file, :text, isWhole: _) in found.take(limit))
      '- ${oneLine('${OlderNotes.folder}/${file.name}', 120)} (your notes)\n'
          '   ${oneLine(text, 450)}',
  ];
}
