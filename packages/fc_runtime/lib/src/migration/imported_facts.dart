import '../services/memory/memory_text.dart';
import '../services/shared/threat_scan.dart';
import 'memory_limit.dart';

/// The name of a file with facts of version 1 that did not fit into the memory
/// on [day].
String importedFileOf(DateTime day) =>
    'imported-${day.toLocal().toIso8601String().substring(0, 10)}.md';

final RegExp _importedFile = RegExp(r'^imported-\d{4}-\d{2}-\d{2}\.md$');

bool isImportedFile(String name) => _importedFile.hasMatch(name);

/// What such a file says: for each document a title, and then one fact after
/// another with an empty line between them.
String textOfFacts(Map<MemoryLimit, List<String>> facts) => [
  for (final MapEntry(key: document, value: facts) in facts.entries)
    if (facts.isNotEmpty) ...['# ${document.fileName}', ...facts],
].join('\n\n');

/// The facts in a [text] that [textOfFacts] has made, or 2.0.0 the same way.
Map<MemoryLimit, List<String>> factsInText(String text) {
  final facts = <MemoryLimit, List<String>>{};
  List<String>? section;
  final open = <String>[];
  var inCode = false;

  void close() {
    final fact = stripInvisible(open.join('\n')).trim();
    open.clear();
    inCode = false;
    if (fact.isNotEmpty) section?.add(fact);
  }

  for (final line in normalizeLines(text).split('\n')) {
    final document = MemoryLimit.values
        .where((it) => line == '# ${it.fileName}')
        .firstOrNull;
    if (document != null) {
      close();
      section = facts[document] ??= [];
    } else if (line.trim().isEmpty && !inCode) {
      close();
    } else {
      // Code has empty lines of its own. It can begin behind a heading.
      if (line.trimLeft().startsWith('```') ||
          open.isEmpty && _codeBehindHeading.hasMatch(line)) {
        inCode = !inCode;
      }
      open.add(line);
    }
  }
  close();
  return facts;
}

final RegExp _codeBehindHeading = RegExp(r': ```[^`]*$');
