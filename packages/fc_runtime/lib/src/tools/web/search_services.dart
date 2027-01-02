import '../../kernel/kernel.dart';
import '../tool_failure.dart';
import 'search_backends.dart';
import 'search_problem.dart';
import 'web_region.dart';

/// Names under which the keys of search services are kept in the keychain.
abstract final class WebSecrets {
  static const String brave = 'web_brave';
  static const String tavily = 'web_tavily';
}

/// Where the services are. Tests have their own.
typedef SearchEndpoints = ({
  Uri? brave,
  Uri? tavily,
  Uri? duckDuckGo,
  Uri? duckDuckGoPictures,
});

/// Who answers a search, in the order in which they are asked.
///
/// With `auto` these are the services that are set up and then DuckDuckGo. Words
/// for a service the user picked go to nobody else, unless the user allows it
/// with `web.search_fallback`, and words for a server of the user never do.
final class SearchServices {
  SearchServices(this._kernel, [this._at]);

  final Kernel _kernel;
  final SearchEndpoints? _at;

  /// Whether another service could step in if the user allowed it.
  bool get couldFallBack =>
      const {'brave', 'brave-free', 'tavily'}.contains(_wanted) &&
      !_mayFallBack;

  String get _wanted =>
      _kernel.setting('web.search_backend', 'auto').trim().toLowerCase();

  bool get _mayFallBack => _kernel.setting('web.search_fallback', false);

  Uri? get _server {
    final server = Uri.tryParse(_kernel.setting('web.searxng_url', '').trim());
    return server != null &&
            server.host.isNotEmpty &&
            (server.isScheme('http') || server.isScheme('https'))
        ? server
        : null;
  }

  /// Throws a [ToolFailure] when the service the user picked is not set up.
  Future<List<SearchBackend>> all() async {
    final others = [if (_mayFallBack) _duckDuckGo];
    switch (_wanted) {
      case 'brave' || 'brave-free':
        return [
          await _brave() ?? (throw _missing('a key', SearchProblem.keyMissing)),
          ...others,
        ];
      case 'tavily':
        return [
          await _tavily() ??
              (throw _missing('a key', SearchProblem.keyMissing)),
          ...others,
        ];
      case 'searxng':
        return [
          _searxng ??
              (throw _missing(
                'the address of the server',
                SearchProblem.serverMissing,
              )),
        ];
      case 'duckduckgo' || 'ddgs':
        return [_duckDuckGo];
      case 'auto' || '':
        if (_searxng case final own?) return [own];
        return [?await _brave(), ?await _tavily(), _duckDuckGo];
      case final wanted:
        throw ToolFailure(
          'The search service "$wanted" in the settings is not known. Use '
          'auto, brave, tavily, searxng or duckduckgo.',
          problem: SearchProblem.serviceUnknown.name,
        );
    }
  }

  static ToolFailure _missing(String what, SearchProblem problem) =>
      ToolFailure(
        'The chosen search service needs $what. The user can enter it in the '
        'web search settings.',
        problem: problem.name,
      );

  WebRegion get _region => WebRegion.of(_kernel.host.status.locale);

  SearchBackend get _duckDuckGo => DuckDuckGoSearch(
    region: _region,
    endpoint: _at?.duckDuckGo,
    pictures: _at?.duckDuckGoPictures,
  );

  SearchBackend? get _searxng => switch (_server) {
    null => null,
    final server => SearxngSearch(server, region: _region),
  };

  Future<SearchBackend?> _brave() async =>
      switch (await _key(WebSecrets.brave)) {
        null => null,
        final key => BraveSearch(key, region: _region, endpoint: _at?.brave),
      };

  Future<SearchBackend?> _tavily() async =>
      switch (await _key(WebSecrets.tavily)) {
        null => null,
        final key => TavilySearch(key, region: _region, endpoint: _at?.tavily),
      };

  Future<String?> _key(String name) async {
    final value = (await _kernel.host.secrets.read(name))?.trim() ?? '';
    return value.isEmpty ? null : value;
  }
}
