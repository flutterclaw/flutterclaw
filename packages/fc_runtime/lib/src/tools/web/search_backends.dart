import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:html/parser.dart' as html;

import '../net/safe_http.dart';
import '../tool_failure.dart';
import 'image_search.dart';
import 'search_answers.dart';
import 'search_problem.dart';
import 'search_regions.dart';
import 'web_region.dart';

export 'image_search.dart' show ImageHit;

final class WebHit {
  const WebHit({required this.title, required this.url, required this.snippet});

  final String title;
  final String url;
  final String snippet;
}

/// A service that answers search queries.
abstract interface class SearchBackend {
  String get name;

  /// Throws a [ToolFailure] or a [SafeHttpException].
  Future<List<WebHit>> search(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  });

  /// The same for pictures.
  Future<List<ImageHit>> images(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  });
}

final class BraveSearch implements SearchBackend {
  BraveSearch(this._key, {this._region = WebRegion.unknown, Uri? endpoint})
    : _endpoint =
          endpoint ??
          Uri.parse('https://api.search.brave.com/res/v1/web/search');

  final String _key;
  final WebRegion _region;
  final Uri _endpoint;

  @override
  String get name => 'Brave Search';

  @override
  Future<List<ImageHit>> images(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) => braveImages(
    _endpoint,
    _key,
    query,
    region: _region,
    limit: limit,
    http: http,
    cancel: cancel,
  );

  @override
  Future<List<WebHit>> search(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) async {
    final response = await http.send(
      'GET',
      _endpoint.replace(
        queryParameters: {
          'q': query,
          'count': '${limit.clamp(1, 20)}',
          ..._region.brave,
        },
      ),
      cancel: cancel,
      headers: const {'Accept': 'application/json'},
      credentials: {'X-Subscription-Token': _key},
    );
    final json = await readSearchJson(response, name);
    return [
      for (final item in json.object('web')?.objects('results') ?? <JsonMap>[])
        WebHit(
          title: plainSnippet(item.str('title')),
          url: item.str('url') ?? '',
          snippet: plainSnippet(item.str('description')),
        ),
    ];
  }
}

final class TavilySearch implements SearchBackend {
  TavilySearch(this._key, {this._region = WebRegion.unknown, Uri? endpoint})
    : _endpoint = endpoint ?? Uri.parse('https://api.tavily.com/search');

  final String _key;
  final WebRegion _region;
  final Uri _endpoint;

  @override
  String get name => 'Tavily';

  @override
  Future<List<ImageHit>> images(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) => tavilyImages(
    _endpoint,
    _key,
    query,
    region: _region,
    http: http,
    cancel: cancel,
  );

  @override
  Future<List<WebHit>> search(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) async {
    final response = await http.send(
      'POST',
      _endpoint,
      cancel: cancel,
      headers: const {'Content-Type': 'application/json'},
      credentials: {'Authorization': 'Bearer $_key'},
      body: utf8.encode(
        jsonEncode({
          'query': query,
          'max_results': limit.clamp(1, 20),
          'country': ?_region.tavily,
        }),
      ),
    );
    final json = await readSearchJson(response, name);
    return [
      for (final item in json.objects('results'))
        WebHit(
          title: plainSnippet(item.str('title')),
          url: item.str('url') ?? '',
          snippet: plainSnippet(item.str('content')),
        ),
    ];
  }
}

/// A SearXNG server of the user, which may be in the local network.
final class SearxngSearch implements SearchBackend {
  const SearxngSearch(this._server, {this._region = WebRegion.unknown});

  final Uri _server;
  final WebRegion _region;

  @override
  String get name => 'SearXNG';

  @override
  Future<List<ImageHit>> images(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) async => searxngImages(
    await _ask(
      {'q': query, 'categories': 'images'},
      http: http,
      cancel: cancel,
    ),
    limit: limit,
  );

  Future<SafeHttpResponse> _ask(
    Map<String, String> query, {
    required SafeHttp http,
    required CancelToken cancel,
  }) async {
    final base = _server.path.endsWith('/') ? _server.path : '${_server.path}/';
    final path = base.endsWith('/search/') ? base : '${base}search';
    final response = await http.send(
      'GET',
      _server.replace(
        path: path,
        queryParameters: {...query, 'format': 'json', 'language': ?_region.tag},
      ),
      cancel: cancel,
      headers: const {'Accept': 'application/json'},
      reach: ConfiguredReach(_server),
    );
    if (response.status == 403) {
      response.discard();
      throw ToolFailure(
        'The SearXNG server does not allow the JSON format. It has to be '
        'turned on under search.formats in its settings.yml.',
        wasExecuted: true,
        problem: SearchProblem.formatOff.name,
      );
    }
    return response;
  }

  @override
  Future<List<WebHit>> search(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) async {
    final response = await _ask({'q': query}, http: http, cancel: cancel);
    final json = await readSearchJson(response, name);
    return [
      for (final item in json.objects('results').take(limit))
        WebHit(
          title: plainSnippet(item.str('title')),
          url: item.str('url') ?? '',
          snippet: plainSnippet(item.str('content')),
        ),
    ];
  }
}

/// The page of DuckDuckGo for browsers without scripts. Needs no account, but
/// blocks addresses that ask too often.
final class DuckDuckGoSearch implements SearchBackend {
  DuckDuckGoSearch({
    this._region = WebRegion.unknown,
    Uri? endpoint,
    Uri? pictures,
  }) : _endpoint = endpoint ?? Uri.parse('https://html.duckduckgo.com/html/'),
       _pictures = pictures ?? Uri.parse('https://duckduckgo.com/');

  final WebRegion _region;
  final Uri _endpoint;
  final Uri _pictures;

  @override
  String get name => 'DuckDuckGo';

  @override
  Future<List<ImageHit>> images(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) => duckDuckGoImages(
    _pictures,
    query,
    region: _region,
    http: http,
    cancel: cancel,
  );

  @override
  Future<List<WebHit>> search(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) async {
    final response = await http.send(
      'POST',
      _endpoint,
      cancel: cancel,
      headers: {
        // The plain name of the app: DuckDuckGo asks for a person when the
        // client of Dart says it is a Mozilla browser, as other requests do.
        'User-Agent': 'FlutterClaw',
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'text/html',
        'Accept-Language': _region.acceptLanguage,
      },
      // Without a region it goes by the address of the connection.
      body: utf8.encode(
        Uri(queryParameters: {'q': query, 'kl': ?_region.duckDuckGo}).query,
      ),
    );
    final text = await readSearchAnswer(response);
    final document = html.parse(text);
    final hits = <WebHit>[];
    for (final result in document.querySelectorAll('.result')) {
      if (result.classes.contains('result--ad')) continue;
      final link = result.querySelector('a.result__a');
      final url = _target(link?.attributes['href']);
      if (link == null || url == null) continue;
      hits.add(
        WebHit(
          title: plainSnippet(link.text),
          url: url,
          snippet: plainSnippet(result.querySelector('.result__snippet')?.text),
        ),
      );
      if (hits.length >= limit) break;
    }
    if (hits.isEmpty &&
        (response.status != 200 || !text.contains('no-results'))) {
      throw ToolFailure(
        'DuckDuckGo wants to see a person and gave no results. Do not search '
        'again right away. Open a known page with web_extract, or tell the '
        'user that a key for Brave Search or Tavily, or an own SearXNG server, '
        'can be set in the web search settings.',
        wasExecuted: true,
        problem: SearchProblem.personWanted.name,
      );
    }
    return hits;
  }

  /// Results lead through a counter that has the real address as a parameter.
  static String? _target(String? href) {
    if (href == null) return null;
    final url = Uri.tryParse(href.startsWith('//') ? 'https:$href' : href);
    if (url == null) return null;
    if (url.host.endsWith('duckduckgo.com')) {
      final target = RegExp('[?&]uddg=([^&#]*)').firstMatch(href)?[1];
      return target == null || !url.path.startsWith('/l/')
          ? null
          : decodedPart(target.replaceAll('+', ' '));
    }
    return url.hasScheme ? href : null;
  }
}
