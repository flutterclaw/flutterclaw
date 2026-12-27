import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

extension WebSearchWords on Words {
  String searchService(SearchService service) => switch (service) {
    SearchService.automatic => servicesSearchAuto,
    SearchService.duckDuckGo => 'DuckDuckGo',
    SearchService.brave => 'Brave',
    SearchService.tavily => 'Tavily',
    SearchService.ownServer => servicesSearchOwn,
  };

  /// What it needs, or how it stands.
  String aboutSearchService(SearchService service, WebSearchState state) =>
      switch (service) {
        SearchService.automatic => servicesSearchAutoText,
        SearchService.duckDuckGo => servicesSearchFree,
        SearchService.brave || SearchService.tavily =>
          state.isSetUp(service)
              ? servicesSearchHasKey
              : servicesSearchWantsKey(searchService(service)),
        SearchService.ownServer => switch (state.server) {
          final server? => server.host,
          null => servicesSearchOwnText,
        },
      };

  /// Why a search did not work. What the service said is in English.
  String searchTrouble(Trouble trouble) => switch (trouble.kind) {
    TroubleKind.refusedByMachine => switch (said(trouble.detail)) {
      final details? => servicesDetails(details),
      null => servicesSearchFailed,
    },
    _ => this.trouble(trouble),
  };
}
