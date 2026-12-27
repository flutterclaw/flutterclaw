import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/chat.dart';
import '../ports/memory.dart';

final Logger _log = Logger('fc.client.store');

/// Writes the end of a conversation as one JSON object per line, in steps that
/// are short enough to be done between two frames.
///
/// Rows are taken from the newest backwards until one of the limits is reached.
final class PageEncoder {
  /// Throws a [JsonUnsupportedObjectError] if the facts are not JSON.
  PageEncoder(this._page) : facts = jsonEncode(_page.facts) {
    _next = _page.rows.length - 1;
    _room -= facts.length;
  }

  static const int maxRows = 200;
  static const int maxBytes = 512 * 1024;

  final RememberedPage _page;
  final String facts;
  final List<Uint8List> _lines = [];
  late int _next;
  int _room = maxBytes;

  /// Encodes one more row. False when there is nothing left to do. Throws a
  /// [JsonUnsupportedObjectError] for a row that is not JSON.
  bool step() {
    if (_next < 0 || _lines.length == maxRows) return false;
    final line = _encoder.convert(_page.rows[_next]);
    if (line.length + 1 > _room) return false;
    _room -= line.length + 1;
    _lines.add(line is Uint8List ? line : Uint8List.fromList(line));
    _next--;
    return true;
  }

  static final JsonUtf8Encoder _encoder = JsonUtf8Encoder();

  /// What was encoded so far.
  Uint8List take() {
    final content = Uint8List(max(0, maxBytes - facts.length - _room));
    var at = 0;
    for (final line in _lines.reversed) {
      content.setAll(at, line);
      at += line.length;
      content[at++] = 0x0a;
    }
    return content;
  }
}

/// Fills [encoded] with all of [pages]. One element for every row that was
/// encoded, so that there can be pauses in between.
Iterable<void> encodePages(
  Map<ChatRef, RememberedPage> pages,
  Map<ChatRef, PageEncoder> encoded, {
  required void Function(ChatRef chat) onBroken,
}) sync* {
  for (final MapEntry(key: ref, value: page) in pages.entries) {
    try {
      final encoder = encoded[ref] = PageEncoder(page);
      while (encoder.step()) {
        yield null;
      }
    } on JsonUnsupportedObjectError catch (error, stack) {
      _log.severe('A page holds something that is not JSON', null, stack);
      assert(false, 'Not JSON: ${error.unsupportedObject.runtimeType}');
      encoded.remove(ref);
      onBroken(ref);
    }
  }
}

/// The rows of a page, each decoded when it is asked for.
final class LazyRows extends ListBase<JsonMap> {
  LazyRows(this._content) {
    for (var at = 0; at < _content.length; at++) {
      if (_content[at] == 0x0a) _ends.add(at);
    }
    _rows = List.filled(_ends.length, null);
  }

  final Uint8List _content;
  final List<int> _ends = [];
  late final List<JsonMap?> _rows;

  static final Converter<List<int>, Object?> _decoder = utf8.decoder.fuse(
    json.decoder,
  );

  @override
  int get length => _ends.length;

  @override
  set length(int value) => throw UnsupportedError('A page cannot change');

  @override
  JsonMap operator [](int index) => _rows[index] ??= _decode(index);

  @override
  void operator []=(int index, JsonMap value) =>
      throw UnsupportedError('A page cannot change');

  JsonMap _decode(int index) {
    final start = index == 0 ? 0 : _ends[index - 1] + 1;
    final line = Uint8List.sublistView(_content, start, _ends[index]);
    return asJsonMap(_decoder.convert(line)) ?? const {};
  }
}
