import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';

/// Ranks tools for a query with BM25 over names, descriptions and argument
/// names. A name counts several times, because models usually know roughly what
/// they are looking for.
List<ToolDescriptor> rankTools(
  List<ToolDescriptor> tools,
  String query, {
  int limit = 5,
}) {
  final terms = wordsOf(query).toSet();
  if (terms.isEmpty || tools.isEmpty) return const [];
  final wanted = query.trim().toLowerCase();
  final documents = [for (final tool in tools) _documentOf(tool)];
  final averageLength =
      documents.fold(0, (sum, words) => sum + words.length) / tools.length;
  final frequency = <String, int>{
    for (final term in terms)
      term: documents
          .where((words) => words.any((w) => _matches(w, term)))
          .length,
  };
  final scored = <({double score, ToolDescriptor tool})>[];
  for (final (index, words) in documents.indexed) {
    var score = 0.0;
    for (final term in terms) {
      final count = words.where((word) => _matches(word, term)).length;
      if (count == 0) continue;
      final documentsWithTerm = frequency[term]!;
      final idf = log(
        1 +
            (tools.length - documentsWithTerm + 0.5) /
                (documentsWithTerm + 0.5),
      );
      score +=
          idf *
          count *
          (_k1 + 1) /
          (count + _k1 * (1 - _b + _b * words.length / averageLength));
    }
    if (tools[index].name.toLowerCase() == wanted) score += 1000;
    if (score > 0) scored.add((score: score, tool: tools[index]));
  }
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.tool.name.compareTo(b.tool.name);
  });
  return [for (final entry in scored.take(limit)) entry.tool];
}

const double _k1 = 1.2;
const double _b = 0.75;

/// Lower-case words of [text]; names are split at underscores and capitals.
Iterable<String> wordsOf(String text) => text
    .replaceAllMapped(
      RegExp('([a-z0-9])([A-Z])'),
      (match) => '${match[1]} ${match[2]}',
    )
    .toLowerCase()
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((word) => word.length > 1 && !_stopWords.contains(word))
    .map(_stem);

List<String> _documentOf(ToolDescriptor tool) {
  final name = wordsOf(tool.name).toList();
  return [
    ...name,
    ...name,
    ...name,
    ...wordsOf(tool.toolset),
    ...wordsOf(tool.description),
    for (final MapEntry(:key, :value)
        in (tool.parameters.object('properties') ?? const {}).entries) ...[
      ...wordsOf(key),
      ...wordsOf(asJsonMap(value)?.str('description') ?? ''),
    ],
  ];
}

bool _matches(String word, String term) =>
    word == term || (term.length > 3 && word.startsWith(term));

/// Removes the endings that differ between a request and a description.
String _stem(String word) {
  for (final ending in const ['ing', 'es', 's', 'ed']) {
    if (word.length > ending.length + 3 && word.endsWith(ending)) {
      return word.substring(0, word.length - ending.length);
    }
  }
  return word;
}

const Set<String> _stopWords = {
  'the', 'an', 'and', 'or', 'to', 'of', 'in', 'on', 'for', 'with', 'is', //
  'it', 'by', 'from', 'as', 'at', 'be', 'this', 'that', 'my', 'me', 'can',
  'use', 'tool', 'tools',
};
