import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../net/safe_http.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'browser_hint.dart';
import 'search_backends.dart';
import 'search_problem.dart';
import 'search_services.dart';

export 'search_services.dart' show WebSecrets;

/// `web_search`.
final class WebSearchTool extends Tool {
  WebSearchTool(this._kernel, this._http, {SearchEndpoints? endpoints})
    : _services = SearchServices(_kernel, endpoints);

  final Kernel _kernel;
  final SafeHttp _http;
  final SearchServices _services;

  /// What another service can do better.
  static final Set<String> _passedOn = {
    SearchProblem.keyRefused.name,
    SearchProblem.limitReached.name,
    SearchProblem.unreachable.name,
    SearchProblem.badAnswer.name,
    SearchProblem.personWanted.name,
  };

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
    // Long enough for a second service after one that does not answer.
    timeout: const Duration(seconds: 90),
  );

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.str('query') ?? '',
        explanation: say('Searches the web.'),
      );

  static Future<T> _reached<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on SafeHttpException catch (error) {
      throw ToolFailure(
        error.message,
        wasExecuted: error.wasSent,
        problem: SearchProblem.unreachable.name,
      );
    }
  }

  Future<ToolResult> _images(
    SearchBackend backend,
    String query,
    int limit,
    ToolContext context,
  ) async {
    bool isWeb(String url) =>
        url.startsWith('https://') || url.startsWith('http://');
    final found = await _reached(
      () => backend.images(
        query,
        limit: limit,
        http: _http,
        cancel: context.cancel,
      ),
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
    final find = arguments.str('kind')?.trim() == 'images' ? _images : _pages;
    final failures = <String, ToolFailure>{};
    for (final service in await _services.all()) {
      try {
        final result = await find(service, query, limit, context);
        return failures.isEmpty
            ? result
            : _instead(result, service, failures.values.first);
      } on ToolFailure catch (failure) {
        if (!_passedOn.contains(failure.problem)) rethrow;
        failures[service.name] = failure;
      }
    }
    final first = failures.values.first;
    final others = failures.keys.skip(1).join(' and ');
    throw ToolFailure(
      [
        first.message,
        if (others.isNotEmpty) '$others did not work either.',
        if (_services.couldFallBack)
          'In the settings the user can allow DuckDuckGo to step in '
              '(web.search_fallback).',
        if (failures.values.last.problem == SearchProblem.personWanted.name)
          ?_inBrowser(query, context),
      ].join(' '),
      wasExecuted: failures.values.any((failure) => failure.wasExecuted),
      problem: first.problem,
    );
  }

  /// The results of [service], with why they are not from the one that should
  /// have answered.
  static ToolResult _instead(
    ToolResult result,
    SearchBackend service,
    ToolFailure why,
  ) => ToolResult(
    text:
        '[These results are from ${service.name}, because the search service '
        'did not work: ${why.message}]\n\n${result.text}',
    summary: result.summary,
    data: {...result.data, 'problem': ?why.problem},
  );

  /// A way on where somebody can show that they are a person.
  String? _inBrowser(String query, ToolContext context) =>
      hasBrowser(_kernel, context) &&
          _kernel.interactions.canAsk(context.principal)
      ? 'The search may also open with $browserTool (find it with '
            'tool_search): ${Uri.https('duckduckgo.com', '/', {'q': query})}'
      : null;

  Future<ToolResult> _pages(
    SearchBackend backend,
    String query,
    int limit,
    ToolContext context,
  ) async {
    final found = await _reached(
      () => backend.search(
        query,
        limit: limit,
        http: _http,
        cancel: context.cancel,
      ),
    );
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
}
