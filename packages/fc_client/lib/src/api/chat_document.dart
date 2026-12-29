import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// Writes a chat as Markdown that people can read anywhere.
final class ChatDocument {
  ChatDocument(String title, {this.withWork = false, String? model})
    : _out = StringBuffer('# $title\n') {
    if (withWork && model != null && model.isNotEmpty) {
      _out.write('\nModel: $model\n');
    }
  }

  /// Of what a tool got and answered.
  static const int _mostCall = 300;
  static const int _mostResult = 600;

  /// Whether the tools of the agent are part of it.
  final bool withWork;
  final StringBuffer _out;

  void remark(String text) => _out.write('\n_${text}_\n');

  void said(String who, String text) {
    final shown = text.trim();
    if (shown.isNotEmpty) _out.write('\n## $who\n\n$shown\n');
  }

  void used(String tool, JsonMap arguments) {
    if (!withWork || tool.isEmpty) return;
    _out.write('\n### Tool: $tool\n');
    if (arguments.isNotEmpty) _block(jsonEncode(arguments), _mostCall);
  }

  void answered(String? tool, String text) {
    if (!withWork) return;
    _out.write('\n### Result${tool == null ? '' : ' of $tool'}\n');
    _block(text.trim(), _mostResult);
  }

  void _block(String text, int most) {
    if (text.isEmpty) return;
    // A fence longer than any in the text, or the text would end the block.
    final longest = RegExp('`{3,}')
        .allMatches(text)
        .fold(2, (most, run) => run[0]!.length > most ? run[0]!.length : most);
    final fence = '`' * (longest + 1);
    _out.write('\n${fence}text\n${_beginning(text, most)}\n$fence\n');
  }

  static String _beginning(String text, int most) {
    if (text.length <= most) return text;
    // Without half a character at the end.
    final isLow = text.codeUnitAt(most) & 0xfc00 == 0xdc00;
    final kept = text.substring(0, isLow ? most - 1 : most).trimRight();
    return '$kept … (${text.length - kept.length} more characters)';
  }

  @override
  String toString() => _out.toString();
}
