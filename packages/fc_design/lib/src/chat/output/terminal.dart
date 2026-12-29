import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'ansi.dart';
import 'ansi_colors.dart';
import 'code_block.dart';
import 'excerpt.dart';
import 'lasting_head.dart';
import 'reader.dart';
import 'well_header.dart';

/// What a program wrote, with its colors.
class FcOutput extends StatefulWidget {
  const FcOutput({
    required this.text,
    this.title,
    this.preview = 12,
    this.id,
    this.hasHead = true,
    super.key,
  });

  /// May contain the control sequences of a terminal.
  final String text;

  /// Defaults to "Output".
  final String? title;

  /// Lines that are shown before "Show all". Null shows them all.
  final int? preview;

  /// Remembers inside of a transcript whether everything is shown.
  final Object? id;

  /// Without a title and the button that copies, for a few lines of something
  /// that still runs.
  final bool hasHead;

  @override
  State<FcOutput> createState() => _FcOutputState();
}

class _FcOutputState extends State<FcOutput> {
  late List<String> _lines;

  /// Read as far as something has been shown.
  final _read = <List<AnsiPiece>>[];
  var _reader = AnsiReader();

  @override
  void initState() {
    super.initState();
    _lines = AnsiReader.lines(widget.text);
  }

  @override
  void didUpdateWidget(FcOutput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    _lines = AnsiReader.lines(widget.text);
    _read.clear();
    _reader = AnsiReader();
  }

  List<List<AnsiPiece>> _first(int count) {
    while (_read.length < count) {
      _read.add(_reader.line(_lines[_read.length]));
    }
    return _read.sublist(0, count);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final title = widget.title ?? words.output;
    if (widget.text.trim().isEmpty) {
      return Text(
        words.noOutput,
        style: context.type.callout.copyWith(
          color: context.colors.textSecondary,
        ),
      );
    }
    return Semantics(
      container: true,
      child: CodeWell(
        child: widget.hasHead
            ? LastingHead(
                head: WellHeader(
                  label: title,
                  copy: () => AnsiReader.plain(widget.text),
                ),
                body: _body(title),
              )
            : Padding(
                padding: const EdgeInsets.only(top: FcSpace.x3),
                child: _body(title),
              ),
      ),
    );
  }

  Widget _body(String title) => Excerpt(
    id: widget.id,
    lines: _lines.length,
    preview: widget.preview,
    title: title,
    text: () => widget.text,
    builder: (context, count) => Directionality(
      textDirection: TextDirection.ltr,
      child: SideScroll(
        padding: const EdgeInsets.fromLTRB(
          FcSpace.x3,
          0,
          FcSpace.x3,
          FcSpace.x3,
        ),
        child: AnsiText(
          lines: _first(count),
          colors: AnsiColors(context.colors),
        ),
      ),
    ),
  );
}
