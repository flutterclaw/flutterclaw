import 'package:fc_runtime/fc_runtime.dart' show MessageRecord;

final RegExp _aWord = RegExp(r'\b[a-z]+\d+z\b');

/// Everything that is said or done has a word that nothing else has.
String? wordIn(String text) => _aWord.firstMatch(text)?[0];

String short(String text) =>
    text.length > 90 ? '${text.substring(0, 90)}…' : text;

/// What a chat consists of, independent of how the app writes it down: all
/// words in their order, what each tool brought, and what was said at the end of
/// a turn.
typedef ChatFacts = ({
  List<String> order,
  Map<String, String> results,
  Set<String> answers,
});

ChatFacts factsOf(List<MessageRecord> rows) {
  final order = <String>[];
  final results = <String, String>{};
  final calls = <String, String>{};
  final answers = <String?, String?>{};
  for (final row in rows) {
    if (row.role == 'tool') {
      final word = wordIn(row.text);
      final place = calls[row.toolCallId];
      if (word != null && place != null) results[place] = word;
      continue;
    }
    order.addAll([?wordIn(row.reasoning ?? ''), ?wordIn(row.text)]);
    if (row.role == 'assistant') {
      answers[row.turnId] = row.finish == 'stop' ? wordIn(row.text) : null;
    }
    for (final call in row.toolCalls) {
      final place = wordIn(call.argumentsJson)!;
      order.add(place);
      calls[call.id] = place;
    }
  }
  return (
    order: order,
    results: results,
    answers: answers.values.nonNulls.toSet(),
  );
}

String tableOf(List<MessageRecord> rows) => [
  for (final row in rows)
    '${row.id} ${row.turnId} ${row.role} ${row.displayKind} ${row.finish} '
        '${short(row.text)} '
        '${row.toolCalls.map((call) => call.argumentsJson)}',
].join('\n');
