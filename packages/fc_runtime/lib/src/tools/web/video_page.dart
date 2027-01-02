import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../addresses/web_address.dart';
import '../killable_work.dart';
import '../net/safe_http.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'video_facts.dart';
import 'web_page.dart';
import 'web_region.dart';

const Set<String> _hosts = {
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'music.youtube.com',
  'youtube-nocookie.com',
  'www.youtube-nocookie.com',
};

final RegExp _id = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _idInQuery = RegExp('(?:^|&)v=([^&]*)');

/// The page of the video that [url] leads to, or null when it is no video of
/// YouTube.
///
/// Links that are shared have many forms, and some of them say who shared them.
/// With [keepsToSite] a link of another site is none, because only that site may
/// be asked.
Uri? videoPageOf(Uri url, {bool keepsToSite = false}) {
  final host = url.host.toLowerCase();
  // Not decoded: an identifier has nothing that is, and the rest may be broken.
  final id = switch (url.path.split('/').skip(1).toList()) {
    [final id, ...] when host == 'youtu.be' => id,
    _ when !_hosts.contains(host) => null,
    ['watch', ...] => _idInQuery.firstMatch(url.query)?[1],
    // These two play a list and whatever a channel sends just now.
    ['embed', 'videoseries' || 'live_stream', ...] => null,
    ['shorts' || 'live' || 'embed' || 'v', final id, ...] => id,
    _ => null,
  };
  if (id == null || !_id.hasMatch(id)) return null;
  final page = Uri(
    scheme: url.scheme,
    host: 'www.youtube.com',
    port: url.hasPort ? url.port : null,
    path: '/watch',
    queryParameters: {'v': id},
  );
  return keepsToSite && WebAddress.siteOf(page) != WebAddress.siteOf(url)
      ? null
      : page;
}

/// What YouTube writes about the video of [page], which comes from
/// [videoPageOf]. The words that are spoken in it are not there: YouTube gives
/// them to its own players only.
///
/// The page may be refused to a program, or ask for consent first. Then the
/// official address for other sites still tells the title and the channel.
Future<FetchedPage> fetchVideo(
  SafeHttp http,
  Uri page, {
  required CancelToken cancel,
  bool keepsToSite = false,
  WebRegion region = WebRegion.unknown,
}) async {
  Future<SafeHttpResponse> ask(Uri url, Duration timeout) => http.send(
    'GET',
    url,
    cancel: cancel,
    keepsToSite: keepsToSite,
    headers: pageHeaders(region.acceptLanguage),
    timeout: timeout,
  );
  final facts =
      await _fromPage(() => ask(page, _forPage), cancel) ??
      await _fromCard(await ask(_cardOf(page), _forCard));
  return FetchedPage(
    url: page,
    title: facts.title ?? '',
    text: _markdown(facts),
  );
}

// Together with the reading they stay below the time limit of the tool.
const Duration _forPage = Duration(seconds: 20);
const Duration _forCard = Duration(seconds: 10);

Uri _cardOf(Uri page) => page.replace(
  path: '/oembed',
  queryParameters: {
    'format': 'json',
    'url': 'https://www.youtube.com/watch?v=${page.queryParameters['v']}',
  },
);

/// Null when the page tells nothing, for whatever reason.
Future<VideoFacts?> _fromPage(
  Future<SafeHttpResponse> Function() ask,
  CancelToken cancel,
) async {
  try {
    final response = await ask();
    if (!response.isOk) {
      response.discard();
      return null;
    }
    final (:bytes, wasCut: _) = await response.read(
      maxBytes: 5 * 1024 * 1024,
      timeout: _forPage,
    );
    final facts = await runKillable(
      readVideoPage,
      utf8.decode(bytes, allowMalformed: true),
      cancel: cancel,
      timeLimit: _forPage,
    );
    return facts.title == null ? null : facts;
  } on SafeHttpException {
    return null;
  } on TimeoutException {
    return null;
  } on IsolateWorkFailed {
    return null;
  }
}

Future<VideoFacts> _fromCard(SafeHttpResponse response) async {
  if (!response.isOk) {
    response.discard();
    throw switch (response.status) {
      400 || 404 => const ToolFailure(
        'YouTube knows no video with this address.',
        wasExecuted: true,
      ),
      final status => ToolFailure(
        'YouTube tells nothing about this video ($status), not even its title. '
        'It may be private, or YouTube does not answer programs now.',
        wasExecuted: true,
        problem: blockedPage,
      ),
    };
  }
  final (:bytes, wasCut: _) = await response.read(
    maxBytes: 256 * 1024,
    timeout: _forCard,
  );
  final facts = readVideoCard(utf8.decode(bytes, allowMalformed: true));
  if (facts.title != null) return facts;
  throw const ToolFailure(
    'YouTube tells nothing about this video, not even its title.',
    wasExecuted: true,
    problem: blockedPage,
  );
}

String _markdown(VideoFacts facts) {
  final missing = [
    if (facts.channel == null) 'channel',
    if (facts.date == null) 'date',
    if (facts.length == null) 'length',
    if (facts.description == null) 'description',
  ];
  return [
    [
      if (facts.channel case final channel?)
        'Channel: ${oneLine(channel, 200)}',
      if (facts.date case final date?) 'Date: ${oneLine(date, 100)}',
      if (facts.length case final length?) 'Length: ${_clock(length)}',
      if (missing.isNotEmpty) 'Not found: ${missing.join(', ')}',
    ].join('\n'),
    if (facts.chapters.isNotEmpty)
      [
        'Chapters:',
        for (final (:at, :title) in facts.chapters)
          '- ${_clock(at)} ${oneLine(title, 200)}',
      ].join('\n'),
    if (facts.description case final description?)
      'Description:\n\n$description',
  ].join('\n\n');
}

/// `3:05`, or `1:03:05`.
String _clock(Duration time) {
  String two(int value) => '$value'.padLeft(2, '0');
  final minutes = time.inMinutes.remainder(60);
  final seconds = two(time.inSeconds.remainder(60));
  return time.inHours == 0
      ? '$minutes:$seconds'
      : '${time.inHours}:${two(minutes)}:$seconds';
}
