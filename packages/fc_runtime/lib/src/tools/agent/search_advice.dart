import '../../store/search_words.dart';
import '../text_window.dart';

/// What to try when nothing has any of the words of [query]. A model takes an
/// empty result for "that was never said", so it has to hear what was not looked
/// for.
List<String> adviceAfterNothing(String query) {
  final words = SearchWords.of(query);
  final leftOut = words.loose?.leftOut ?? const [];
  return [
    if (leftOut.isNotEmpty)
      'Short words were not looked for alone: '
          '${oneLine(leftOut.map((word) => '"$word"').join(', '), 200)}. '
          'Search for one of them by itself if it matters.',
    if (query.contains(' '))
      'Try other words for the same thing.'
    else if (words.mayBeJoined)
      'Try single words with spaces between them.',
  ];
}
