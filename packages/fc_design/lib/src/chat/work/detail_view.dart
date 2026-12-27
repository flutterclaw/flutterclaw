import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../output/code_block.dart';
import '../output/diff.dart';
import '../output/terminal.dart';
import 'entry.dart';

/// Shows the raw input or output of a step in the form that suits it.
class DetailView extends StatelessWidget {
  const DetailView({required this.detail, required this.id, super.key});

  final FcDetail detail;
  final Object id;

  static const _preview = 12;

  @override
  Widget build(BuildContext context) {
    final FcDetail(:title, :text, :language) = detail;
    Widget code(String code) => FcCodeBlock(
      code: code,
      language: language,
      title: title,
      preview: _preview,
      id: id,
    );
    return detail.when(
      code: () => code(text),
      json: () => code(prettyJson(text)),
      output: () =>
          FcOutput(text: text, title: title, preview: _preview, id: id),
      diff: () => FcDiff(patch: text, title: title, id: id),
    );
  }
}

/// [text] with one value per line, or unchanged if it is no JSON.
String prettyJson(String text) {
  // Longer than anyone reads, and slow enough to be felt.
  if (text.length > 200000) return text;
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(text));
  } on FormatException {
    return text;
  }
}
