import 'package:fc_core/fc_core.dart';

/// What YouTube tells about a video. Null is what it did not tell.
typedef VideoFacts = ({
  String? title,
  String? channel,
  String? date,
  Duration? length,
  String? description,
  List<({Duration at, String title})> chapters,
});

/// What the [html] of the page of a video says about it. The page has no text,
/// only data for its scripts, in a form that YouTube may change at any time.
/// So nothing is relied on, and what is not found is null.
VideoFacts readVideoPage(String html) {
  final data = _dataIn(html, 'ytInitialData');
  final player = _dataIn(html, 'ytInitialPlayerResponse');
  final details = player?.object('videoDetails');
  final more = player
      ?.object('microformat')
      ?.object('playerMicroformatRenderer');
  final main = _find(data, 'videoPrimaryInfoRenderer');
  final second = _find(data, 'videoSecondaryInfoRenderer');
  final header = _find(data, 'videoDescriptionHeaderRenderer');
  final seconds = details?.integer('lengthSeconds') ?? 0;
  return (
    title:
        _text(main?['title']) ??
        _text(header?['title']) ??
        details?.text('title'),
    channel:
        _text(header?['channel']) ??
        _text(
          second?.object('owner')?.object('videoOwnerRenderer')?['title'],
        ) ??
        details?.text('author'),
    date:
        _dayOf(more?.text('publishDate')) ??
        _text(header?['publishDate']) ??
        _text(main?['dateText']),
    // Zero is what a live stream has.
    length: seconds > 0 ? Duration(seconds: seconds) : null,
    // The other one has its long addresses cut off.
    description:
        details?.text('shortDescription') ??
        _text(second?['attributedDescription'])?.replaceAll('\u00a0', ' '),
    chapters: _chaptersIn(_find(data, 'multiMarkersPlayerBarRenderer')),
  );
}

List<({Duration at, String title})> _chaptersIn(JsonMap? bar) {
  for (final markers in bar?.objects('markersMap') ?? const <JsonMap>[]) {
    final chapters = [
      for (final entry
          in markers.object('value')?.objects('chapters') ?? const <JsonMap>[])
        if (entry.object('chapterRenderer') case final chapter?)
          if ((chapter.integer('timeRangeStartMillis'), _text(chapter['title']))
              case (final at?, final title?))
            (at: Duration(milliseconds: at), title: title),
    ];
    if (chapters.isNotEmpty) return chapters;
  }
  return const [];
}

/// The day of a time such as `2009-10-24T23:57:33-07:00`.
String? _dayOf(String? time) =>
    time == null ? null : RegExp(r'^\d{4}-\d\d-\d\d').stringMatch(time);

/// A text of YouTube, which it writes in one of three ways.
String? _text(Object? value) {
  final map = asJsonMap(value);
  if (map == null) return null;
  final text =
      map.str('simpleText') ??
      map.str('content') ??
      map.objects('runs').map((run) => run.str('text') ?? '').join();
  return text.trim().isEmpty ? null : text.trim();
}

/// The first object under [key], wherever it is: things move between releases
/// of the site, and their names stay.
JsonMap? _find(Object? node, String key) {
  if (node is List<Object?>) {
    for (final entry in node) {
      if (_find(entry, key) case final found?) return found;
    }
  } else if (node is Map<String, Object?>) {
    if (asJsonMap(node[key]) case final found?) return found;
    for (final value in node.values) {
      if (_find(value, key) case final found?) return found;
    }
  }
  return null;
}

/// What the page assigns to the variable [name]: an object, or for phones a
/// string with the JSON of one.
///
/// A description with such an assignment in it is not taken for one, because
/// its quotes and backslashes are escaped there.
JsonMap? _dataIn(String html, String name) {
  final start = RegExp('$name["\'\\]]*\\s*=\\s*(?=\\{"|\'\\\\x7b)')
      .firstMatch(html)
      ?.end;
  if (start == null) return null;
  final isQuoted = html[start] == "'";
  final end = isQuoted ? _endOfString(html, start) : _endOfObject(html, start);
  if (end == null) return null;
  final source = html.substring(start, end);
  return tryDecodeJsonObject(isQuoted ? _unquoted(source) : source);
}

/// Behind the string that begins at [start].
int? _endOfString(String text, int start) {
  final quote = text[start];
  for (var i = start + 1; i < text.length; i++) {
    if (text[i] == quote) return i + 1;
    if (text[i] == r'\') i++;
  }
  return null;
}

/// Behind the object that begins at [start].
int? _endOfObject(String text, int start) {
  var depth = 0;
  for (var i = start; i < text.length; i++) {
    switch (text[i]) {
      case '{':
        depth++;
      case '}':
        depth--;
        if (depth == 0) return i + 1;
      case '"':
        final end = _endOfString(text, i);
        if (end == null) return null;
        i = end - 1;
    }
  }
  return null;
}

/// The value of a string of JavaScript with its quotes, as far as YouTube uses
/// escapes.
String _unquoted(String source) => source
    .substring(1, source.length - 1)
    .replaceAllMapped(
      RegExp(r'\\(?:x([0-9a-fA-F]{2})|u([0-9a-fA-F]{4})|([^xu]))'),
      (match) => switch ((match[1] ?? match[2], match[3])) {
        (final code?, _) => String.fromCharCode(int.parse(code, radix: 16)),
        (_, 'n') => '\n',
        (_, final letter) => letter ?? '',
      },
    );

/// What the description of a video for other sites says, in the JSON of
/// https://oembed.com.
VideoFacts readVideoCard(String json) {
  final card = tryDecodeJsonObject(json);
  return (
    title: card?.text('title'),
    channel: card?.text('author_name'),
    date: null,
    length: null,
    description: null,
    chapters: const [],
  );
}
