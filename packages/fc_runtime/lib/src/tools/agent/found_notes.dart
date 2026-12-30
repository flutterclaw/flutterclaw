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
      _entry(file, oneLine(text, 450)),
  ];
}

/// The notes [agent] has of the days from [after] on and before [before], with
/// how each begins. The latest day comes first, or the earliest with
/// [oldestFirst].
List<String> notesOfDays(
  AgentProfile agent, {
  required int limit,
  DateTime? after,
  DateTime? before,
  bool oldestFirst = false,
}) {
  final notes = OlderNotes(agent.workspace);
  final files = [
    for (final file in notes.files)
      if (file.day case final day?)
        if ((after == null || !day.isBefore(after)) &&
            (before == null || day.isBefore(before)))
          file,
  ];
  return [
    for (final file in (oldestFirst ? files : files.reversed).take(limit))
      _entry(file, oneLine(notes.read(file), 200)),
  ];
}

String _entry(NotesFile file, String text) =>
    '- ${oneLine('${OlderNotes.folder}/${file.name}', 120)} (your notes)\n'
    '   $text';
