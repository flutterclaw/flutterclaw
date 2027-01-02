import 'package:fc_core/fc_core.dart';

/// The words that somebody picked out of a message they answer, or null. Those of
/// a rich message come beside an empty text.
String? pickedWords(JsonMap? quote) {
  if (quote == null) return null;
  final text = quote.str('text') ?? '';
  if (text.isNotEmpty) return text;
  final words = TelegramRich._quoted(quote.list('rich_texts')).text;
  return words.isEmpty ? null : words;
}

/// What the blocks of a `rich_message` say and hold, in their order.
final class TelegramRich {
  TelegramRich.read(JsonMap message) {
    _blocks(message.list('blocks'), 0);
  }

  TelegramRich._quoted(List<Object?> texts) {
    for (final text in texts) {
      _newLine();
      _inline(text, 0);
    }
  }

  /// Nothing that a person writes is nested as deep as this.
  static const _maxDepth = 32;

  /// The name of somebody as Telegram finds it in a plain text.
  static final _mention = RegExp(
    r'(?<![A-Za-z0-9_`/])@[A-Za-z0-9_]{2,32}(?![A-Za-z0-9_])',
  );

  /// What a mention in them does not mean: code is quoted, and the words of a
  /// link are a title.
  static const _silent = {'code', 'pre', 'url', 'link', 'text_link'};

  final StringBuffer _words = StringBuffer();
  bool _isNewLine = true;

  /// Where the text names somebody, as the `entities` of a plain message do.
  final List<JsonMap> mentions = [];

  /// The blocks that can hold a file, under the same names as in a message.
  final List<JsonMap> holders = [];

  String get text => _words.toString().trimRight();

  void _write(String text) {
    if (text.isEmpty) return;
    _words.write(text);
    _isNewLine = text.endsWith('\n');
  }

  void _newLine() {
    if (!_isNewLine) _write('\n');
  }

  void _blocks(List<Object?> blocks, int depth) {
    if (depth > _maxDepth) return;
    for (final block in blocks) {
      _newLine();
      if (asJsonMap(block) case final block?) {
        _block(block, depth);
      } else {
        _inline(block, depth);
      }
    }
  }

  void _block(JsonMap block, int depth) {
    holders.add(block);
    final isSilent = _silent.contains(block.str('type'));
    for (final key in const ['summary', 'text', 'expression', 'caption']) {
      if (block[key] == null) continue;
      _newLine();
      _inline(block[key], depth + 1, isSilent: isSilent);
    }
    for (final row in block.list('cells')) {
      _newLine();
      final cells = row is List<Object?> ? row : [row];
      for (final (index, cell) in cells.indexed) {
        if (index > 0) _write(' | ');
        _inline(cell, depth + 1);
      }
    }
    for (final item in block.list('items')) {
      _newLine();
      final map = asJsonMap(item);
      _write('${map?.text('label') ?? '-'} ');
      // The words of the item stand behind its label.
      _isNewLine = true;
      _blocks(map?['blocks'] == null ? [item] : map!.list('blocks'), depth + 1);
    }
    _blocks(block.list('blocks'), depth + 1);
  }

  /// [node] is a text, a list of such, or one with a style.
  void _inline(Object? node, int depth, {bool isSilent = false}) {
    if (depth > _maxDepth) return;
    if (node is String) {
      if (!isSilent) _findMentions(node);
      return _write(node);
    }
    if (node is List<Object?>) {
      for (final part in node) {
        _inline(part, depth + 1, isSilent: isSilent);
      }
      return;
    }
    final map = asJsonMap(node);
    if (map == null) return;
    final type = map.str('type');
    final start = _words.length;
    _inline(
      map['text'] ?? map['expression'] ?? map['alternative_text'],
      depth + 1,
      isSilent: isSilent || _silent.contains(type),
    );
    if (type == 'text_mention' && !isSilent) {
      mentions.add({
        'type': type,
        'offset': start,
        'length': _words.length - start,
        'user': map['user'],
      });
    }
  }

  void _findMentions(String text) {
    for (final match in _mention.allMatches(text)) {
      mentions.add({
        'type': 'mention',
        'offset': _words.length + match.start,
        'length': match.end - match.start,
      });
    }
  }
}
