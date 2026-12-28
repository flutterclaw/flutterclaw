import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart' show SearchProblem;

export 'package:fc_runtime/fc_runtime.dart' show SearchProblem;

/// Who finds things on the web for the agents of this phone.
abstract interface class WebSearch {
  Live<WebSearchState> get state;

  Future<void> choose(SearchService service);

  /// Keeps the key of [service] in the keychain. Whether the company takes it
  /// shows with [tryOut].
  Future<void> setKey(SearchService service, String key);

  Future<void> removeKey(SearchService service);

  /// Sets the address of [SearchService.ownServer], or forgets it.
  Future<void> setServer(Uri? address);

  /// Searches the web once for [word], exactly as an agent does, and returns
  /// how many results came. Throws why it does not work; `Trouble.reason` is the
  /// name of a [SearchProblem], if it is one of them.
  Future<int> tryOut(String word);
}

enum SearchService {
  /// The first one that is set up: a server of one's own, Brave, Tavily, and
  /// DuckDuckGo, which needs nothing.
  automatic('auto'),
  duckDuckGo('duckduckgo'),
  brave('brave'),
  tavily('tavily'),

  /// A SearXNG.
  ownServer('searxng');

  const SearchService(this.id);

  /// Its name in the setting `web.search_backend`.
  final String id;

  bool get needsKey => this == brave || this == tavily;
}

final class WebSearchState {
  const WebSearchState({
    this.chosen = SearchService.automatic,
    this.withKey = const {},
    this.server,
  });

  /// Null when somebody wrote a name into the settings that nobody knows.
  final SearchService? chosen;

  /// Those whose key is in the keychain.
  final Set<SearchService> withKey;

  /// The address of [SearchService.ownServer].
  final Uri? server;

  bool isSetUp(SearchService service) => switch (service) {
    SearchService.automatic || SearchService.duckDuckGo => true,
    SearchService.brave || SearchService.tavily => withKey.contains(service),
    SearchService.ownServer => server != null,
  };

  /// The one that answers now. Null when the chosen one lacks its key or its
  /// address, so that no agent can search.
  SearchService? get answering => switch (chosen) {
    null => null,
    SearchService.automatic => const [
      SearchService.ownServer,
      SearchService.brave,
      SearchService.tavily,
      SearchService.duckDuckGo,
    ].firstWhere(isSetUp),
    final service => isSetUp(service) ? service : null,
  };

  @override
  bool operator ==(Object other) =>
      other is WebSearchState &&
      other.chosen == chosen &&
      other.withKey.length == withKey.length &&
      other.withKey.containsAll(withKey) &&
      other.server == server;

  @override
  int get hashCode =>
      Object.hash(chosen, Object.hashAllUnordered(withKey), server);
}
