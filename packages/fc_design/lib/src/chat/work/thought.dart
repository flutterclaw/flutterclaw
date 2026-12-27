import 'package:flutter/widgets.dart';

import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../markdown/markdown.dart';
import '../reply_stream.dart';
import '../strings.dart';
import 'foldable.dart';
import 'quiet_line.dart';
import 'time_text.dart';

/// What the agent thought, folded into one line.
class FcThought extends StatelessWidget {
  /// Thinking that is over.
  const FcThought({
    required String this.text,
    required Duration this.duration,
    this.id,
    super.key,
  }) : stream = null,
       startedAt = null;

  /// Thinking that goes on. Its time counts up.
  const FcThought.live({
    required FcReplyStream this.stream,
    required DateTime this.startedAt,
    this.id,
    super.key,
  }) : text = null,
       duration = null;

  final String? text;
  final Duration? duration;
  final FcReplyStream? stream;
  final DateTime? startedAt;

  /// Remembers inside of a transcript whether it is open.
  final Object? id;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    return Foldable(
      id: id,
      header: (context, open, toggle) => QuietLine(
        open: open,
        onTap: toggle,
        label: duration == null ? words.thinking : words.thoughtFor(duration!),
        time: startedAt == null
            ? null
            : (style) =>
                  TimeText(since: startedAt, prefix: ' · ', style: style),
      ),
      body: (context) => ThoughtText(text: text, stream: stream),
    );
  }
}

/// The words of a thought, with a line at their side.
class ThoughtText extends StatelessWidget {
  const ThoughtText({this.text, this.stream, super.key});

  final String? text;
  final FcReplyStream? stream;

  @override
  Widget build(BuildContext context) {
    final style = context.type.callout.copyWith(
      color: context.colors.textSecondary,
    );
    return Semantics(
      container: true,
      child: Container(
        margin: const EdgeInsets.only(top: FcSpace.x1, bottom: FcSpace.x1),
        padding: const EdgeInsetsDirectional.only(start: FcSpace.x3),
        decoration: BoxDecoration(
          border: BorderDirectional(
            start: BorderSide(color: context.colors.line, width: 2),
          ),
        ),
        child: stream == null
            ? FcMarkdown(text: text!, style: style)
            : FcMarkdown.live(stream: stream!, style: style),
      ),
    );
  }
}
