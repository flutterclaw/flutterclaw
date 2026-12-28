import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:html/parser.dart' as html;

import '../net/safe_http.dart';
import '../tool_failure.dart';
import 'search_problem.dart';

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
}

const int _maxBytes = 2 * 1024 * 1024;

Future<String> _read(SafeHttpResponse response) async {
  final (:bytes, wasCut: _) = await response.read(maxBytes: _maxBytes);
  return decodeText(bytes, response.charset);
}

/// Reads a JSON answer. [service] is named when the key is refused.
Future<JsonMap> _readJson(SafeHttpResponse response, String service) async {
  final text = await _read(response);
  switch (response.status) {
    case 401 || 403:
      throw ToolFailure(
        '$service refused the key. The user can enter a new one in the web '
        'search settings.',
        wasExecuted: true,
        problem: SearchProblem.keyRefused.name,
      );
    case 429 || 432 || 433:
      throw ToolFailure(
        'The limit of the $service account is reached. Try again later or ask '
        'the user to choose another search service.',
        wasExecuted: true,
        problem: SearchProblem.limitReached.name,
      );
    case >= 400:
      throw ToolFailure(
        '$service answered with an error (${response.status}).',
        wasExecuted: true,
        problem: SearchProblem.badAnswer.name,
      );
  }
  return tryDecodeJsonObject(text) ??
      (throw ToolFailure(
        '$service sent an answer that is not JSON.',
        wasExecuted: true,
        problem: SearchProblem.badAnswer.name,
      ));
}

/// Snippets come with markup for the matching words.
String _plain(String? text) => text == null || text.isEmpty
    ? ''
    : (html.parseFragment(text).text ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

final class BraveSearch implements SearchBackend {
  BraveSearch(this._key, {Uri? endpoint})
    : _endpoint =
          endpoint ??
          Uri.parse('https://api.search.brave.com/res/v1/web/search');

  final String _key;
  final Uri _endpoint;

  @override
  String get name => 'Brave Search';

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
        queryParameters: {'q': query, 'count': '${limit.clamp(1, 20)}'},
      ),
      cancel: cancel,
      headers: const {'Accept': 'application/json'},
      credentials: {'X-Subscription-Token': _key},
    );
    final json = await _readJson(response, name);
    return [
      for (final item in json.object('web')?.objects('results') ?? <JsonMap>[])
        WebHit(
          title: _plain(item.str('title')),
          url: item.str('url') ?? '',
          snippet: _plain(item.str('description')),
        ),
    ];
  }
}

final class TavilySearch implements SearchBackend {
  TavilySearch(this._key, {Uri? endpoint})
    : _endpoint = endpoint ?? Uri.parse('https://api.tavily.com/search');

  final String _key;
  final Uri _endpoint;

  @override
  String get name => 'Tavily';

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
        jsonEncode({'query': query, 'max_results': limit.clamp(1, 20)}),
      ),
    );
    final json = await _readJson(response, name);
    return [
      for (final item in json.objects('results'))
        WebHit(
          title: _plain(item.str('title')),
          url: item.str('url') ?? '',
          snippet: _plain(item.str('content')),
        ),
    ];
  }
}

/// A SearXNG server of the user, which may be in the local network.
final class SearxngSearch implements SearchBackend {
  const SearxngSearch(this._server);

  final Uri _server;

  @override
  String get name => 'SearXNG';

  @override
  Future<List<WebHit>> search(
    String query, {
    required int limit,
    required SafeHttp http,
    required CancelToken cancel,
  }) async {
    final base = _server.path.endsWith('/') ? _server.path : '${_server.path}/';
    final path = base.endsWith('/search/') ? base : '${base}search';
    final response = await http.send(
      'GET',
      _server.replace(
        path: path,
        queryParameters: {'q': query, 'format': 'json'},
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
    final json = await _readJson(response, name);
    return [
      for (final item in json.objects('results').take(limit))
        WebHit(
          title: _plain(item.str('title')),
          url: item.str('url') ?? '',
          snippet: _plain(item.str('content')),
        ),
    ];
  }
}

/// The page of DuckDuckGo for browsers without scripts. Needs no account, but
/// blocks addresses that ask too often.
final class DuckDuckGoSearch implements SearchBackend {
  DuckDuckGoSearch({Uri? endpoint})
    : _endpoint = endpoint ?? Uri.parse('https://html.duckduckgo.com/html/');

  final Uri _endpoint;

  @override
  String get name => 'DuckDuckGo';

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
      headers: const {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'text/html',
        'Accept-Language': 'en-US,en;q=0.8',
      },
      body: utf8.encode('q=${Uri.encodeQueryComponent(query)}'),
    );
    final text = await _read(response);
    final document = html.parse(text);
    final hits = <WebHit>[];
    for (final result in document.querySelectorAll('.result')) {
      if (result.classes.contains('result--ad')) continue;
      final link = result.querySelector('a.result__a');
      final url = _target(link?.attributes['href']);
      if (link == null || url == null) continue;
      hits.add(
        WebHit(
          title: _plain(link.text),
          url: url,
          snippet: _plain(result.querySelector('.result__snippet')?.text),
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
      return url.path.startsWith('/l/') ? url.queryParameters['uddg'] : null;
    }
    return url.hasScheme ? href : null;
  }
}
