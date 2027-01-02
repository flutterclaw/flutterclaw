import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../net/safe_http.dart';
import '../tool_failure.dart';
import 'search_answers.dart';
import 'search_problem.dart';
import 'search_regions.dart';
import 'web_region.dart';

/// A picture a search found.
final class ImageHit {
  const ImageHit({
    required this.title,
    required this.image,
    this.page = '',
    this.width,
    this.height,
  });

  final String title;

  /// The address of the picture itself.
  final String image;

  /// The page it is on, where the service says.
  final String page;
  final int? width;
  final int? height;
}

Future<List<ImageHit>> braveImages(
  Uri webEndpoint,
  String key,
  String query, {
  required WebRegion region,
  required int limit,
  required SafeHttp http,
  required CancelToken cancel,
}) async {
  final response = await http.send(
    'GET',
    webEndpoint
        .resolve('../images/search')
        .replace(
          queryParameters: {'q': query, 'count': '$limit', ...region.brave},
        ),
    cancel: cancel,
    headers: const {'Accept': 'application/json'},
    credentials: {'X-Subscription-Token': key},
  );
  final json = await readSearchJson(response, 'Brave Search');
  return [
    for (final item in json.objects('results'))
      ImageHit(
        title: plainSnippet(item.str('title')),
        image: item.object('properties')?.str('url') ?? '',
        page: item.str('url') ?? '',
        width: item.object('properties')?.integer('width'),
        height: item.object('properties')?.integer('height'),
      ),
  ];
}

Future<List<ImageHit>> tavilyImages(
  Uri endpoint,
  String key,
  String query, {
  required WebRegion region,
  required SafeHttp http,
  required CancelToken cancel,
}) async {
  final response = await http.send(
    'POST',
    endpoint,
    cancel: cancel,
    headers: const {'Content-Type': 'application/json'},
    credentials: {'Authorization': 'Bearer $key'},
    body: utf8.encode(
      jsonEncode({
        'query': query,
        'max_results': 1,
        'include_images': true,
        'include_image_descriptions': true,
        'country': ?region.tavily,
      }),
    ),
  );
  final json = await readSearchJson(response, 'Tavily');
  return [
    for (final item in json.list('images'))
      switch (item) {
        final String url => ImageHit(title: '', image: url),
        final Map<String, Object?> map => ImageHit(
          title: plainSnippet(map.str('description')),
          image: map.str('url') ?? '',
        ),
        _ => const ImageHit(title: '', image: ''),
      },
  ];
}

Future<List<ImageHit>> searxngImages(
  SafeHttpResponse response, {
  required int limit,
}) async {
  final json = await readSearchJson(response, 'SearXNG');
  return [
    for (final item in json.objects('results').take(limit))
      ImageHit(
        title: plainSnippet(item.str('title')),
        image: item.str('img_src') ?? '',
        page: item.str('url') ?? '',
      ),
  ];
}

/// The picture search of the page of DuckDuckGo. It hands out a number with the
/// page of a search, without which it gives no pictures.
Future<List<ImageHit>> duckDuckGoImages(
  Uri endpoint,
  String query, {
  required WebRegion region,
  required SafeHttp http,
  required CancelToken cancel,
}) async {
  final page = await http.send(
    'GET',
    endpoint.replace(
      queryParameters: {'q': query, 'iax': 'images', 'ia': 'images'},
    ),
    cancel: cancel,
    headers: const {'Accept': 'text/html'},
  );
  final number = RegExp(r'''vqd=["']?([\d-]+)''')
      .firstMatch(await readSearchAnswer(page))
      ?.group(1);
  ToolFailure blocked() => ToolFailure(
    'DuckDuckGo gave no pictures. Do not search again right away. A key for '
    'Brave Search or Tavily, or an own SearXNG server, can be set in the web '
    'search settings.',
    wasExecuted: true,
    problem: SearchProblem.personWanted.name,
  );
  if (number == null) throw blocked();
  final response = await http.send(
    'GET',
    endpoint.replace(
      path: '${endpoint.path}i.js',
      queryParameters: {
        // Its name for all regions.
        'l': region.duckDuckGo ?? 'wt-wt',
        'o': 'json',
        'q': query,
        'vqd': number,
        'f': ',,,',
        'p': '1',
      },
    ),
    cancel: cancel,
    headers: {'Accept': 'application/json', 'Referer': '${endpoint.origin}/'},
  );
  if (response.status != 200) {
    response.discard();
    throw blocked();
  }
  final json = await readSearchJson(response, 'DuckDuckGo');
  return [
    for (final item in json.objects('results'))
      ImageHit(
        title: plainSnippet(item.str('title')),
        image: item.str('image') ?? '',
        page: item.str('url') ?? '',
        width: item.integer('width'),
        height: item.integer('height'),
      ),
  ];
}
