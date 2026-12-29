import 'dart:convert';
import 'dart:typed_data';

/// Cuts the output of a program into lines.
///
/// A line that is longer than [_limit] is not kept: [_onTooLong] is called once
/// and the rest of it is skipped, so that a server cannot fill the memory of the
/// phone.
final class McpLines {
  McpLines(this._onLine, {required this._onTooLong, required this._limit});

  final void Function(String line) _onLine;
  final void Function() _onTooLong;
  final int _limit;
  final BytesBuilder _open = BytesBuilder(copy: false);
  bool _isSkipping = false;

  static const int _newline = 0x0a;

  void add(List<int> chunk) {
    var from = 0;
    while (from < chunk.length) {
      final end = chunk.indexOf(_newline, from);
      _take(chunk.sublist(from, end < 0 ? chunk.length : end));
      if (end < 0) return;
      _finish();
      from = end + 1;
    }
  }

  void _take(List<int> part) {
    if (_isSkipping) return;
    if (_open.length + part.length > _limit) {
      _open.clear();
      _isSkipping = true;
      _onTooLong();
      return;
    }
    _open.add(part);
  }

  void _finish() {
    if (_isSkipping) {
      _isSkipping = false;
      return;
    }
    final line = utf8.decode(_open.takeBytes(), allowMalformed: true);
    if (line.trim().isNotEmpty) _onLine(line);
  }
}
