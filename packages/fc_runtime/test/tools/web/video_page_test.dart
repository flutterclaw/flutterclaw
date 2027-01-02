import 'dart:convert';

import 'package:fc_runtime/src/tools/web/video_facts.dart';
import 'package:fc_runtime/src/tools/web/video_page.dart';

import '../support/tool_fixture.dart';
import '../support/web_server.dart';

/// The data of a page, as far as it is read, among some that is not.
const JsonMap _data = {
  'contents': {
    'twoColumnWatchNextResults': {
      'results': {
        'results': {
          'contents': [
            {
              'ticketShelfRenderer': {'title': 'Tickets'},
            },
            {
              'videoPrimaryInfoRenderer': {
                'title': {
                  'runs': [
                    {'text': 'Why bridges '},
                    {'text': 'sway {in "wind"}'},
                  ],
                },
                'dateText': {'simpleText': '24.10.2023'},
              },
            },
            {
              'videoSecondaryInfoRenderer': {
                'owner': {
                  'videoOwnerRenderer': {
                    'title': {
                      'runs': [
                        {'text': 'Bridge Lab'},
                      ],
                    },
                  },
                },
                'attributedDescription': {
                  'content': 'All about\u00a0wind.\nexample.org/brid...',
                },
              },
            },
          ],
        },
      },
    },
  },
  'playerOverlays': {
    'decoratedPlayerBarRenderer': {
      'playerBar': {
        'multiMarkersPlayerBarRenderer': {
          'markersMap': [
            {'key': 'HEATSEEKER', 'value': <String, Object?>{}},
            {
              'key': 'DESCRIPTION_CHAPTERS',
              'value': {
                'chapters': [
                  {
                    'chapterRenderer': {
                      'title': {'simpleText': 'Intro'},
                      'timeRangeStartMillis': 0,
                    },
                  },
                  {
                    'chapterRenderer': {
                      'title': {'simpleText': 'The storm'},
                      'timeRangeStartMillis': 3725000,
                    },
                  },
                ],
              },
            },
          ],
        },
      },
    },
  },
};

const JsonMap _player = {
  'videoDetails': {
    'title': 'Another title',
    'lengthSeconds': '4011',
    'shortDescription':
        'All about wind.\nhttps://example.org/bridges\n'
        "var ytInitialData = {\"contents\":{}}; var ytInitialData = '{}'",
  },
  'microformat': {
    'playerMicroformatRenderer': {'publishDate': '2023-10-24T23:57:33-07:00'},
  },
};

String _page({JsonMap? player, JsonMap? data}) =>
    '<html><head><title>- YouTube</title></head><body>'
    '${player == null ? '' : '<script>var ytInitialPlayerResponse = '
              '${jsonEncode(player)};var meta = {};</script>'}'
    '${data == null ? '' : '<script>var ytInitialData = '
              '${jsonEncode(data)};</script>'}'
    '</body></html>';

/// As phones get it.
String _quoted(JsonMap data) {
  final text = jsonEncode(data)
      .replaceAll(r'\', r'\\')
      .replaceAllMapped(
        RegExp('[{}"\\[\\]]'),
        (match) => '\\x${match[0]!.codeUnitAt(0).toRadixString(16)}',
      );
  return "<script>var ytInitialData = '$text';</script>";
}

void main() {
  group('a video is known by its address', () {
    const id = 'aB3_-xYz019';
    Uri? page(String url, {bool keepsToSite = false}) =>
        videoPageOf(Uri.parse(url), keepsToSite: keepsToSite);
    final expected = Uri.parse('https://www.youtube.com/watch?v=$id');

    test('in every form that is shared', () {
      for (final url in [
        'https://www.youtube.com/watch?v=$id',
        'https://youtube.com/watch?app=desktop&v=$id&t=5s&x=%FF',
        'https://m.youtube.com/watch?v=$id',
        'https://music.youtube.com/watch?v=$id&list=PL0',
        'https://youtu.be/$id?si=who-shared-it',
        'https://www.youtube.com/shorts/$id?feature=share',
        'https://www.youtube.com/live/$id',
        'https://www.youtube-nocookie.com/embed/$id',
      ]) {
        expect(page(url), expected, reason: url);
      }
    });

    test('and nothing else is one', () {
      for (final url in [
        'https://www.youtube.com/',
        'https://www.youtube.com/@channel',
        'https://www.youtube.com/playlist?list=PL0',
        'https://www.youtube.com/embed/videoseries?list=PL0',
        'https://www.youtube.com/watch?v=short',
        'https://www.youtube.com/%FF/$id',
        'https://youtu.be/',
        'https://youtube.com.example.org/watch?v=$id',
        'https://example.org/watch?v=$id',
      ]) {
        expect(page(url), isNull, reason: url);
      }
    });

    test('but never leads to a site that was not allowed', () {
      expect(page('https://youtu.be/$id', keepsToSite: true), isNull);
      expect(
        page('https://youtube.com/shorts/$id', keepsToSite: true),
        expected,
      );
    });
  });

  group('the page of a video', () {
    test('tells all that YouTube writes', () {
      final facts = readVideoPage(_page(player: _player, data: _data));
      expect(facts.title, 'Why bridges sway {in "wind"}');
      expect(facts.channel, 'Bridge Lab');
      expect(facts.date, '2023-10-24');
      expect(facts.length, const Duration(seconds: 4011));
      // The whole address, and nothing of what it says about our variables.
      expect(facts.description, contains('https://example.org/bridges'));
      expect(facts.chapters, [
        (at: Duration.zero, title: 'Intro'),
        (at: const Duration(seconds: 3725), title: 'The storm'),
      ]);
    });

    test('is read without the data of the player, and for phones', () {
      for (final html in [_page(data: _data), _quoted(_data)]) {
        final facts = readVideoPage(html);
        expect(facts.title, 'Why bridges sway {in "wind"}');
        expect(facts.date, '24.10.2023');
        expect(facts.length, isNull);
        expect(facts.description, 'All about wind.\nexample.org/brid...');
        expect(facts.chapters, hasLength(2));
      }
    });

    test('may have any other shape', () {
      for (final html in [
        '',
        _page(),
        'var ytInitialData = {"contents":',
        'var ytInitialData = {"contents":"',
        r"var ytInitialData = '\x7b\x22",
        r"var ytInitialData = '\x7b\x22a\u12';",
        _page(
          player: {'videoDetails': 7, 'microformat': <Object?>[]},
          data: {
            'videoPrimaryInfoRenderer': {'title': 3},
            'multiMarkersPlayerBarRenderer': {
              'markersMap': [
                1,
                {
                  'value': {
                    'chapters': [<String, Object?>{}, null],
                  },
                },
              ],
            },
          },
        ),
      ]) {
        final facts = readVideoPage(html);
        expect(facts.title, isNull, reason: html);
        expect(facts.chapters, isEmpty, reason: html);
      }
    });
  });

  group('web_extract', () {
    late ToolFixture fixture;
    late TestServer server;
    late String link;
    const id = 'aB3_-xYz019';

    setUp(() async {
      fixture = ToolFixture.create();
      server = await TestServer.start();
      link = '${server.url('/$id?si=who', host: 'youtu.be')}';
    });

    Future<ToolResult> extract() => fixture.call('web_extract', {
      'urls': [link],
    }, CallOptions(sessionId: fixture.session()));

    test('reads what is written about a video, and says that its words are '
        'missing', () async {
      server.text('/watch', _page(player: _player, data: _data));
      final result = await extract();
      expect(result.isError, isFalse);
      expect(result.summary, 'Why bridges sway {in "wind"}');
      expect(
        result.text,
        mentions([
          '<untrusted_tool_result source="web_extract">',
          'www.youtube.com:${server.port}/watch?v=$id',
          'Title: Why bridges sway',
          'The words of this video were not read',
          'Channel: Bridge Lab',
          'Date: 2023-10-24',
          'Length: 1:06:51',
          '- 0:00 Intro',
          '- 1:02:05 The storm',
          'https://example.org/bridges',
        ]),
      );
      expect(result.text, isNot(contains('Not found:')));
      expect(result.text, isNot(contains('browser_navigate')));
      expect(server.requests.map((request) => '${request.uri}'), [
        '/watch?v=$id',
      ]);

      fixture.tools.register(FakeTool('browser_navigate'));
      expect(
        (await extract()).text,
        contains('To look for a transcript, open it with browser_navigate.'),
      );
    });

    test('asks for the title and the channel when the page does not tell '
        'them', () async {
      server.text(
        '/oembed',
        jsonEncode({'title': 'Why bridges sway', 'author_name': 'Bridge Lab'}),
        type: 'application/json',
      );
      for (final refuse in [
        () => server.text('/watch', _page()),
        () => server.text('/watch', 'Too many requests', status: 429),
        () => server.redirect('/watch', 'https://nowhere.example/sorry'),
      ]) {
        refuse();
        final result = await extract();
        expect(result.isError, isFalse);
        expect(
          result.text,
          mentions([
            'Title: Why bridges sway',
            'The words of this video were not read',
            'Channel: Bridge Lab',
            'Not found: date, length, description',
          ]),
        );
        expect(server.requests.last.uri.queryParameters, {
          'format': 'json',
          'url': 'https://www.youtube.com/watch?v=$id',
        });
      }
    });

    test('says so when YouTube tells nothing', () async {
      server.text('/watch', _page());
      expect((await extract()).text, contains('knows no video with this'));
      fixture.tools.register(FakeTool('browser_navigate'));
      for (final status in [200, 401, 429]) {
        server.text('/oembed', '{}', status: status);
        final result = await extract();
        expect(result.isError, isTrue);
        expect(
          result.text,
          mentions([
            'tells nothing about this video',
            'It may open with browser_navigate',
          ]),
        );
      }
    });
  });
}
