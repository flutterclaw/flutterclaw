import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../app/bar_item.dart';
import '../../app/strings.dart';
import '../../controls/haptics.dart';
import '../../controls/overlays/sheet.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../selection.dart';
import 'ansi.dart';
import 'ansi_colors.dart';

/// Opens a long text, code or output on a sheet. Only what is on the screen is
/// laid out, so the length does not matter.
Future<void> showReader(
  BuildContext context, {
  required String title,
  required String text,
}) {
  final plain = AnsiReader.plain(text);
  return showFcSheet<void>(
    context,
    title: title,
    initial: 0.92,
    items: [
      FcBarItem(
        id: 'copy',
        label: context.strings.copy,
        icon: FcIcon.copy,
        onPressed: () {
          unawaited(Clipboard.setData(ClipboardData(text: plain)));
          FcHaptics.selection();
        },
      ),
    ],
    builder: (context) => _Reader(text: text),
  );
}

class _Reader extends StatefulWidget {
  const _Reader({required this.text});

  final String text;

  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  static const _piece = 40;

  late final List<List<List<AnsiPiece>>> _pieces;

  @override
  void initState() {
    super.initState();
    final reader = AnsiReader();
    final lines = [
      for (final line in AnsiReader.lines(widget.text)) reader.line(line),
    ];
    _pieces = [
      for (var i = 0; i < lines.length; i += _piece)
        lines.sublist(i, (i + _piece).clamp(0, lines.length)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final colors = AnsiColors(context.colors);
    return FcSelectable(
      child: ListView.builder(
        padding: EdgeInsets.fromLTRB(
          FcSpace.x4,
          FcSpace.x2,
          FcSpace.x4,
          FcSpace.x6 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: _pieces.length,
        itemBuilder: (context, index) => Directionality(
          textDirection: TextDirection.ltr,
          child: AnsiText(lines: _pieces[index], colors: colors, wrap: true),
        ),
      ),
    );
  }
}

/// Lines of terminal output in one paragraph.
class AnsiText extends StatelessWidget {
  const AnsiText({
    required this.lines,
    required this.colors,
    this.wrap = false,
    super.key,
  });

  final List<List<AnsiPiece>> lines;
  final AnsiColors colors;
  final bool wrap;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        for (final (index, line) in lines.indexed) ...[
          if (index > 0) const TextSpan(text: '\n'),
          for (final piece in line)
            TextSpan(text: piece.text, style: colors.styleOf(piece.style)),
        ],
      ],
    ),
    softWrap: wrap,
    textAlign: TextAlign.left,
    style: context.type.code.copyWith(color: context.colors.text),
  );
}
