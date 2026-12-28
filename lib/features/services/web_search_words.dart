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

  /// Why a search with [by] did not work.
  String searchTrouble(Trouble trouble, SearchService by) =>
      switch (SearchProblem.values.asNameMap()[trouble.reason]) {
        SearchProblem.keyMissing => servicesSearchNoKey(searchService(by)),
        SearchProblem.serverMissing => servicesSearchNoOwn,
        SearchProblem.serviceUnknown => servicesSearchUnknown,
        SearchProblem.keyRefused => servicesSearchRefusedKey(searchService(by)),
        SearchProblem.limitReached => servicesSearchLimit(searchService(by)),
        SearchProblem.formatOff => servicesSearchFormat,
        SearchProblem.personWanted => servicesSearchPerson,
        SearchProblem.unreachable =>
          by == SearchService.ownServer
              ? servicesSearchUnreachableOwn
              : servicesSearchUnreachable(searchService(by)),
        SearchProblem.badAnswer => servicesSearchBadAnswer(searchService(by)),
        // What went wrong inside of the app is in English.
        null when trouble.kind == TroubleKind.refusedByMachine => switch (said(
          trouble.detail,
        )) {
          final details? =>
            '$servicesSearchFailed\n${servicesDetails(details)}',
          null => servicesSearchFailed,
        },
        null => this.trouble(trouble),
      };
}
