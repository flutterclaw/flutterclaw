/// What people see of the texts Hermes stores: without the marks that are meant
/// for the model, and with the files that are named in them taken out.
library;

import '../api/files.dart';

/// Makes the file at [path] of the machine. [anchor] is the item it belongs to:
/// the same path can hold other bytes later.
typedef FileMaker = ChatFile Function(
  String path, {
  required String anchor,
  String? mimeType,
});

/// A text and the files it named.
typedef TextAndFiles = ({String text, List<ChatFile> files});

const String _quoted =
    r'`[^`\n]+`|"[^"\n]+"|'
    "'[^'\n]+'";

final RegExp _reference = RegExp('^@(image|file):($_quoted|\\S+)\$');
final RegExp _attachedAt = RegExp(
  r'^\[(?:Image|Audio|Video|File) attached at: ([^\n\]|]+?)(?: \| [^\n\]]*)?\]$',
);
final RegExp _attachedContext = RegExp(
  r'(?:^|\n)--- Attached Context ---\s*(?:\n|$)',
);
final RegExp _outOfBand = RegExp(
  r'^\[OUT-OF-BAND USER MESSAGE[^\]]*\]\n?([\s\S]*?)\n?'
  r'\[/OUT-OF-BAND USER MESSAGE\]$',
);

/// Stand-ins for a picture whose reference is in the same text.
const Set<String> _placeholders = {'[screenshot]', '[image]', '[audio]'};

/// A message of the user. [references] are files named beside the text.
TextAndFiles userText(
  String stored, {
  required String anchor,
  required FileMaker file,
  List<String> references = const [],
}) {
  var text = stored;
  final note = _outOfBand.firstMatch(text.trim());
  if (note != null) text = note[1]!;
  final context = _attachedContext.firstMatch(text);
  if (context != null) text = text.substring(0, context.start);

  final paths = <String>[];
  final lines = text.split('\n');
  // Only at the beginning and the end: in the middle of a text, a line that
  // looks like a reference is something the user wants to say.
  var first = 0;
  var last = lines.length;
  while (last > first) {
    final line = lines[last - 1].trim();
    final path = _pathOf(line);
    if (path != null) {
      paths.insert(0, path);
    } else if (line.isNotEmpty && !_isPlaceholder(line, text)) {
      break;
    }
    last--;
  }
  final leading = <String>[];
  while (first < last) {
    final path = _pathOf(lines[first].trim());
    if (path == null) break;
    leading.add(path);
    first++;
  }
  paths.insertAll(0, leading);
  for (final reference in references) {
    final path = _pathOf(reference.trim()) ?? reference.trim();
    if (path.isNotEmpty) paths.add(path);
  }
  return (
    text: lines.sublist(first, last).join('\n').trim(),
    files: _files(paths, anchor, file),
  );
}

bool _isPlaceholder(String line, String text) =>
    _placeholders.contains(line) &&
    (text.contains('@image:') || text.contains(' attached at: '));

/// The path of a line that is nothing but a reference.
String? _pathOf(String line) {
  if (line.isEmpty) return null;
  final reference = _reference.firstMatch(line);
  if (reference != null) return unquoted(reference[2]!);
  return _attachedAt.firstMatch(line)?[1]?.trim();
}

String unquoted(String value) {
  if (value.length < 2) return value;
  final first = value[0];
  return '`"\''.contains(first) && value.endsWith(first)
      ? value.substring(1, value.length - 1)
      : value;
}

final RegExp _mediaLine = RegExp(
  '^[ \\t]*MEDIA:[ \\t]*($_quoted|.+?)[ \\t]*\$',
  multiLine: true,
);
final RegExp _mediaTag = RegExp(
  '[ \\t]*MEDIA:($_quoted|(?:~?/|[A-Za-z]:[\\\\/])'
  r'\S+?\.[A-Za-z0-9]{1,6})(?=[.,;:!?)\]]*(?:\s|$))',
);
final RegExp _directive = RegExp(r'^[ \t]*\[\[\w+\]\][ \t]*$', multiLine: true);

/// A picture of the machine in Markdown. Those on the web stay in the text.
final RegExp _localPicture = RegExp(
  r'!\[[^\]\n]*\]\(<?((?:file://|~?/|[A-Za-z]:[\\/])[^)>\n]+)>?\)',
);
final RegExp _emptyLines = RegExp(r'\n{3,}');

/// What the agent wrote.
TextAndFiles agentText(
  String stored, {
  required String anchor,
  required FileMaker file,
}) {
  // Nearly every text has none of this, and this runs for whole pages.
  final hasPictures = stored.contains('](');
  final hasMedia = stored.contains('MEDIA:') || stored.contains('[[');
  final hasReferences = stored.contains('@image:') || stored.contains('@file:');
  if (!hasPictures && !hasMedia && !hasReferences) {
    return (text: stored.trim(), files: const []);
  }
  final paths = <String>[];
  String take(Match match) {
    paths.add(_withoutScheme(unquoted(match[1]!.trim())));
    return '';
  }

  var text = stored;
  if (hasReferences) {
    final lines = text.trimRight().split('\n');
    final found = <String>[];
    while (lines.isNotEmpty) {
      final path = _pathOf(lines.last.trim());
      if (path == null) break;
      found.insert(0, path);
      lines.removeLast();
    }
    if (found.isNotEmpty) {
      paths.addAll(found);
      text = lines.join('\n');
    }
  }
  if (hasMedia || hasPictures) {
    text = _outsideCode(
      text,
      (prose) => prose
          .replaceAllMapped(_mediaLine, take)
          .replaceAllMapped(_mediaTag, take)
          .replaceAllMapped(_localPicture, take)
          .replaceAll(_directive, ''),
    );
  }
  return (
    text: text.replaceAll(_emptyLines, '\n\n').trim(),
    files: _files(paths, anchor, file),
  );
}

/// Changes [text] but for its fenced code, which is shown as it is.
String _outsideCode(String text, String Function(String prose) change) {
  const fence = '```';
  var open = text.indexOf(fence);
  if (open < 0) return change(text);
  final result = StringBuffer();
  var from = 0;
  while (open >= 0) {
    result.write(change(text.substring(from, open)));
    final close = text.indexOf(fence, open + fence.length);
    from = close < 0 ? text.length : close + fence.length;
    result.write(text.substring(open, from));
    open = close < 0 ? -1 : text.indexOf(fence, from);
  }
  result.write(change(text.substring(from)));
  return result.toString();
}

String _withoutScheme(String path) {
  if (!path.startsWith('file://')) return path;
  try {
    return Uri.parse(path).toFilePath(windows: false);
  } on Object {
    return path.substring('file://'.length);
  }
}

/// Every `MEDIA:` tag in the result of a tool.
Iterable<String> mediaPathsIn(String result) sync* {
  if (!result.contains('MEDIA:')) return;
  for (final match in _mediaTag.allMatches(result)) {
    yield unquoted(match[1]!);
  }
}

List<ChatFile> _files(List<String> paths, String anchor, FileMaker file) =>
    paths.isEmpty
    ? const []
    : List.unmodifiable([
        for (final path in {...paths}) file(path, anchor: anchor),
      ]);
