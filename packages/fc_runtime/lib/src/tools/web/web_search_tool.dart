import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../net/safe_http.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'search_backends.dart';
import 'search_problem.dart';

/// Names under which the keys of search services are kept in the keychain.
abstract final class WebSecrets {
  static const String brave = 'web_brave';
  static const String tavily = 'web_tavily';
}

/// `web_search`.
final class WebSearchTool extends Tool {
  WebSearchTool(this._kernel, this._http, {this.backend});

  final Kernel _kernel;
  final SafeHttp _http;

  /// Used instead of the one from the settings.
  final SearchBackend? backend;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'web_search',
    description:
        'Search the web. Returns titles, addresses and short excerpts; read '
        'pages with web_extract. Operators such as site:example.com, -word or '
        '"exact words" usually work. With kind images it finds pictures: show '
        'one as ![title](address), or save it with web_download to send it.',
    parameters: schema(
      {
        'query': text('What to search for.'),
        'limit': integer('Most results.', min: 1, max: 20, fallback: 5),
        'kind': oneOf(
          const ['pages', 'images'],
          'What to find.',
          fallback: 'pages',
        ),
      },
      required: ['query'],
    ),
    toolset: 'web',
    isEager: true,
    isParallelSafe: true,
    hasUntrustedOutput: true,
    timeout: const Duration(seconds: 60),
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.str('query') ?? '',
        explanation: say('Searches the web.'),
      );

  Future<ToolResult> _images(
    SearchBackend backend,
    String query,
    int limit,
    ToolContext context,
  ) async {
    bool isWeb(String url) =>
        url.startsWith('https://') || url.startsWith('http://');
    final found = await backend.images(
      query,
      limit: limit,
      http: _http,
      cancel: context.cancel,
    );
    final hits = [
      for (final hit in found)
        if (isWeb(hit.image)) hit,
    ].take(limit).toList();
    if (hits.isEmpty) {
      return ToolResult(
        text: 'No pictures for "$query" from ${backend.name}.',
        summary: context.say('Nothing found'),
      );
    }
    return ToolResult(
      text: [
        for (final (index, hit) in hits.indexed)
          [
            '${index + 1}. ${oneLine(hit.title, 200)}',
            '   picture: ${hit.image}',
            if (isWeb(hit.page)) '   page: ${hit.page}',
            if ((hit.width, hit.height) case (final width?, final height?))
              '   size: $width x $height',
          ].join('\n'),
      ].join('\n\n'),
      summary: context.say('Pictures found: {count}', {'count': hits.length}),
      data: {
        'results': [
          for (final hit in hits)
            {'title': hit.title, 'url': hit.image, 'page': hit.page},
        ],
      },
    );
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final query = arguments.requireStr('query').trim();
    if (query.isEmpty) throw const ToolFailure('The query is empty.');
    if (query.length > 1000) throw const ToolFailure('The query is too long.');
    final limit = (arguments.integer('limit') ?? 5).clamp(1, 20);
    final backend = this.backend ?? await _configuredBackend();
    final List<WebHit> found;
    try {
      if (arguments.str('kind')?.trim() == 'images') {
        return await _images(backend, query, limit, context);
      }
      found = await backend.search(
        query,
        limit: limit,
        http: _http,
        cancel: context.cancel,
      );
    } on SafeHttpException catch (error) {
      throw ToolFailure(
        error.message,
        wasExecuted: error.wasSent,
        problem: SearchProblem.unreachable.name,
      );
    }
    final hits = [
      for (final hit in found)
        if (hit.url.startsWith('http')) hit,
    ].take(limit).toList();
    if (hits.isEmpty) {
      return ToolResult(
        text: 'No results for "$query" from ${backend.name}.',
        summary: context.say('Nothing found'),
      );
    }
    return ToolResult(
      text: [
        for (final (index, hit) in hits.indexed)
          '${index + 1}. ${oneLine(hit.title, 200)}\n   ${hit.url}'
              '${hit.snippet.isEmpty ? '' : '\n   ${oneLine(hit.snippet, 500)}'}',
      ].join('\n\n'),
      summary: context.say('Found with {service}: {count}', {
        'service': backend.name,
        'count': hits.length,
      }),
      data: {
        'results': [
          for (final hit in hits)
            {'title': hit.title, 'url': hit.url, 'snippet': hit.snippet},
        ],
      },
    );
  }

  Future<SearchBackend> _configuredBackend() async {
    final secrets = _kernel.host.secrets;
    Future<String?> key(String name) async {
      final value = (await secrets.read(name))?.trim() ?? '';
      return value.isEmpty ? null : value;
    }

    final server = Uri.tryParse(_kernel.setting('web.searxng_url', '').trim());
    final hasServer =
        server != null &&
        server.host.isNotEmpty &&
        (server.isScheme('http') || server.isScheme('https'));
    final wanted = _kernel
        .setting('web.search_backend', 'auto')
        .trim()
        .toLowerCase();
    ToolFailure missing(String what, SearchProblem problem) => ToolFailure(
      'The chosen search service needs $what. The user can enter it in the web '
      'search settings.',
      problem: problem.name,
    );
    switch (wanted) {
      case 'brave' || 'brave-free':
        final brave = await key(WebSecrets.brave);
        return brave == null
            ? throw missing('a key', SearchProblem.keyMissing)
            : BraveSearch(brave);
      case 'tavily':
        final tavily = await key(WebSecrets.tavily);
        return tavily == null
            ? throw missing('a key', SearchProblem.keyMissing)
            : TavilySearch(tavily);
      case 'searxng':
        return hasServer
            ? SearxngSearch(server)
            : throw missing(
                'the address of the server',
                SearchProblem.serverMissing,
              );
      case 'duckduckgo' || 'ddgs':
        return DuckDuckGoSearch();
      case 'auto' || '':
        if (hasServer) return SearxngSearch(server);
        if (await key(WebSecrets.brave) case final brave?) {
          return BraveSearch(brave);
        }
        if (await key(WebSecrets.tavily) case final tavily?) {
          return TavilySearch(tavily);
        }
        return DuckDuckGoSearch();
      default:
        throw ToolFailure(
          'The search service "$wanted" in the settings is not known. Use '
          'auto, brave, tavily, searxng or duckduckgo.',
          problem: SearchProblem.serviceUnknown.name,
        );
    }
  }
}
