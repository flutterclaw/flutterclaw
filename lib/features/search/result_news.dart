import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/announce.dart';

/// Tells a screen reader what the search has found, while the focus stays in the
/// field.
class ResultNews extends StatefulWidget {
  const ResultNews(this.text, {super.key});

  /// Null while the search is still running.
  final String? text;

  @override
  State<ResultNews> createState() => _ResultNewsState();
}

class _ResultNewsState extends State<ResultNews> {
  late String? _said = widget.text;

  @override
  void didUpdateWidget(ResultNews old) {
    super.didUpdateWidget(old);
    final text = widget.text;
    if (text == null || text == _said) return;
    _said = text;
    announceOnApple(context, text);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: !context.fc.isApple,
    label: _said ?? '',
    // Without a size it would not exist for a screen reader.
    child: const SizedBox(height: 1),
  );
}
