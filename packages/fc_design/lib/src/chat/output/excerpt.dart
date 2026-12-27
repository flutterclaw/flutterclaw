import 'package:flutter/widgets.dart';

import '../../controls/button.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../quiet.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import 'reader.dart';

/// Shows the beginning of something long and a button that shows the rest: in
/// place, or on a page of its own when it is so long that it would bury the
/// conversation.
class Excerpt extends StatefulWidget {
  const Excerpt({
    required this.lines,
    required this.builder,
    required this.title,
    required this.text,
    this.preview,
    this.id,
    super.key,
  });

  /// How many there are.
  final int lines;

  /// How many are shown at first. Null shows them all.
  final int? preview;

  /// Remembers inside of a transcript whether everything is shown.
  final Object? id;

  /// Builds the first [count] lines.
  final Widget Function(BuildContext context, int count) builder;

  // For the page.
  final String title;
  final String Function() text;

  /// More than this opens a page.
  static const _inPlace = 300;

  @override
  State<Excerpt> createState() => _ExcerptState();
}

class _ExcerptState extends State<Excerpt> {
  late var _all = FcTranscript.memoryOf(context)?[_key] == true;

  Object? get _key => widget.id == null ? null : ('all', widget.id);

  void _toggle() {
    if (widget.lines > Excerpt._inPlace) {
      showReader(context, title: widget.title, text: widget.text());
      return;
    }
    FcTranscript.keepStill(context);
    setState(() => _all = !_all);
    if (_key case final key?) FcTranscript.memoryOf(context)?[key] = _all;
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview ?? Excerpt._inPlace;
    // A button that reveals one or two lines is worse than those lines.
    if (widget.lines <= preview + 2) {
      return widget.builder(context, widget.lines);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        widget.builder(context, _all ? widget.lines : preview),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: context.colors.line,
                width: context.fc.isApple ? 0.5 : 1,
              ),
            ),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FcSpace.x2),
              child: FcButton(
                label: _all
                    ? context.chatStrings.showLess
                    : context.chatStrings.showAll,
                kind: FcButtonKind.plain,
                size: FcButtonSize.small,
                tint: quietTint(context.colors),
                onPressed: _toggle,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
