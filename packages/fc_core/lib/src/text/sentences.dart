/// [sentences], each complete with its last mark, as one text. Chinese and Japanese
/// have no space between two sentences: their marks bring one along.
String joinSentences(Iterable<String> sentences) {
  final text = StringBuffer();
  var isWide = true;
  for (final sentence in sentences) {
    if (sentence.isEmpty) continue;
    if (!isWide) text.write(' ');
    text.write(sentence);
    isWide = _wideMarks.contains(sentence[sentence.length - 1]);
  }
  return text.toString();
}

const String _wideMarks = '。！？」』）';
