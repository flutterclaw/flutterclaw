import '../../api/session.dart';
import '../../store/search_store.dart';
import '../../store/search_words.dart';
import 'search_span.dart';

/// How well a place fits the words that were asked for.
enum MatchFit {
  words(null),
  insideWords(
    'Nothing has these words by themselves; here they are parts of longer '
    'ones.',
  ),
  someWords('Nothing has every word; these have some of them.');

  const MatchFit(this.note);

  /// What the model has to know about such a result.
  final String? note;
}

/// The places in the conversations of [agentId] that mention [query].
final class SessionMatches {
  const SessionMatches(
    this._search,
    this.query, {
    required this.agentId,
    required this.roles,
    required this.span,
  });

  final SearchStore _search;
  final String query;
  final String agentId;
  final Set<String> roles;
  final SearchSpan span;

  /// The best match of each conversation that is not [excluded], for the first of
  /// [fits] that has any, or else for the last one. [hereId] is the present
  /// conversation.
  (List<SearchHit>, MatchFit) first(
    List<MatchFit> fits, {
    required String? hereId,
    required Set<String> excluded,
  }) => _first(
    fits,
    (fit) => [
      for (final hit in _everywhere(hereId, fit))
        if (!excluded.contains(hit.session.id)) hit,
    ],
  );

  /// The matches in the conversation [sessionId], with the best fit there is.
  (List<SearchHit>, MatchFit) inside(String sessionId) => _first(
    MatchFit.values,
    (fit) => _search.messages(
      query,
      sessionId: sessionId,
      roles: roles,
      after: span.after,
      before: span.before,
      anyWord: fit == MatchFit.someWords,
      insideWords: fit == MatchFit.insideWords,
      limit: 20,
    ),
  );

  (List<SearchHit>, MatchFit) _first(
    List<MatchFit> fits,
    List<SearchHit> Function(MatchFit fit) find,
  ) {
    var (hits, fit) = (const <SearchHit>[], fits.first);
    for (fit in fits) {
      hits = find(fit);
      if (hits.isNotEmpty) break;
    }
    return (fit == MatchFit.someWords ? _mostFirst(hits) : hits, fit);
  }

  List<SearchHit> _mostFirst(List<SearchHit> hits) =>
      SearchWords.of(query).loose?.mostFirst(hits, (hit) => hit.snippet) ??
      hits;

  /// Those whose name fits come first. The model sees what is in the present
  /// one, [hereId], but not what a summary has replaced there.
  Iterable<SearchHit> _everywhere(String? hereId, MatchFit fit) sync* {
    final anyWord = fit == MatchFit.someWords;
    final insideWords = fit == MatchFit.insideWords;
    final SearchSpan(:after, :before) = span;
    if (hereId != null) {
      yield* _search.messages(
        query,
        sessionId: hereId,
        roles: roles,
        after: after,
        before: before,
        isReplaced: true,
        anyWord: anyWord,
        insideWords: insideWords,
        limit: 1,
      );
    }
    final said = {
      for (final hit in _search.messages(
        query,
        agentId: agentId,
        exceptSessionId: hereId,
        roles: roles,
        after: after,
        before: before,
        anyWord: anyWord,
        insideWords: insideWords,
        limit: 100,
      ))
        hit.session.id: hit,
    };
    for (final session in _search.titles(
      query,
      agentId: agentId,
      anyWord: anyWord,
      insideWords: insideWords,
      limit: 100,
    )) {
      if (session.id == hereId) continue;
      if (said.remove(session.id) case final hit?) {
        yield hit;
      } else if ((after == null || !session.lastActivityAt.isBefore(after)) &&
          (before == null || session.startedAt.isBefore(before))) {
        yield SearchHit(session: session, snippet: session.title ?? '');
      }
    }
    yield* said.values;
  }
}
