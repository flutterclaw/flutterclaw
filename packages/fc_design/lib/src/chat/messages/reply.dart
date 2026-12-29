import 'package:flutter/widgets.dart';

import '../../controls/action.dart';
import '../../controls/announce.dart';
import '../../controls/button.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../../foundation/whole_words.dart';
import '../markdown/markdown.dart';
import '../reply_stream.dart';
import '../selection.dart';
import '../strings.dart';
import 'copy.dart';
import 'frame.dart';

/// What the agent answered: text in the full width of the column, without a
/// bubble.
///
/// Screen readers hear once that a reply has arrived, not every piece of it.
class FcReply extends StatefulWidget {
  const FcReply({
    required String this.text,
    required this.agent,
    this.actions = const [],
    this.showActions = false,
    this.time,
    this.note,
    this.noteAction,
    this.onNoteAction,
    this.footer,
    this.onLink,
    this.pictures = const {},
    super.key,
  }) : stream = null;

  /// A reply that is still being written. Give it the key of the finished one, and
  /// nothing starts anew when that takes its place.
  const FcReply.live({
    required FcReplyStream this.stream,
    required this.agent,
    this.onLink,
    super.key,
  }) : text = null,
       actions = const [],
       showActions = false,
       time = null,
       note = null,
       noteAction = null,
       onNoteAction = null,
       footer = null,
       pictures = const {};

  /// Markdown.
  final String? text;
  final FcReplyStream? stream;

  /// Who answers, for the announcement.
  final String agent;

  /// Entries of the menu, between "Copy" and "Select text". Those of section 0
  /// with an icon also stand below the reply.
  final List<FcAction> actions;

  /// Shows the actions below the reply without a tap. For the last one.
  final bool showActions;

  /// Shown on a tap, or next to the actions.
  final String? time;

  /// Why the reply ends here: "Stopped", "Cut short".
  final String? note;

  /// "Continue".
  final String? noteAction;
  final VoidCallback? onNoteAction;

  /// What a machine adds about how the reply was made, as it wrote it. It is not
  /// a part of the text: selecting and copying leave it out.
  final String? footer;

  /// See [FcMarkdown].
  final ValueChanged<Uri>? onLink;

  /// See [FcMarkdown].
  final Set<Uri> pictures;

  @override
  State<FcReply> createState() => _FcReplyState();
}

class _FcReplyState extends State<FcReply> {
  var _selecting = false;

  void _select() {
    // The message can go while its menu is open.
    if (mounted) setState(() => _selecting = true);
  }

  /// Says to Android that the reply is there. Only for one that arrived here.
  var _arrived = false;

  bool get _isOpen => switch (widget.stream) {
    final stream? => !stream.done,
    null => false,
  };

  @override
  void initState() {
    super.initState();
    if (_isOpen) widget.stream!.addListener(_onStream);
  }

  @override
  void didUpdateWidget(FcReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.stream, widget.stream)) return;
    oldWidget.stream?.removeListener(_onStream);
    if (_isOpen) {
      _arrived = false;
      widget.stream!.addListener(_onStream);
    } else if (oldWidget.stream != null && !_arrived) {
      _announce();
    }
  }

  @override
  void dispose() {
    widget.stream?.removeListener(_onStream);
    super.dispose();
  }

  void _onStream() {
    if (_isOpen || _arrived) return;
    setState(_announce);
  }

  void _announce() {
    _arrived = true;
    announceOnApple(context, context.chatStrings.replied(widget.agent));
  }

  String get _text => widget.text ?? widget.stream!.text;

  @override
  Widget build(BuildContext context) {
    final words = context.chatStrings;
    final stream = widget.stream;
    final done = stream == null || stream.done;
    final content = stream != null
        ? FcMarkdown.live(stream: stream, onLink: widget.onLink)
        : FcMarkdown(
            text: widget.text!,
            onLink: widget.onLink,
            pictures: widget.pictures,
          );
    return Stack(
      children: [
        MessageFrame(
          time: widget.time,
          alwaysOpen: widget.showActions,
          menu: !_selecting,
          radius: FcSpace.x3,
          actions: !done
              ? const []
              : [
                  copyAction(context, () => _text),
                  ...widget.actions,
                  FcAction(
                    label: words.selectText,
                    icon: FcIcon.selectText,
                    section: 1,
                    onSelected: _select,
                  ),
                ],
          below: widget.note == null && widget.footer == null
              ? null
              : _Below(widget),
          child: SizedBox(
            width: double.infinity,
            child: FcSelectable(
              selecting: _selecting,
              onDone: () => setState(() => _selecting = false),
              child: content,
            ),
          ),
        ),
        if (_arrived && !context.fc.isApple)
          Semantics(
            container: true,
            liveRegion: true,
            label: words.replied(widget.agent),
            child: const SizedBox(width: 1, height: 1),
          ),
      ],
    );
  }
}

class _Below extends StatelessWidget {
  const _Below(this.reply);

  final FcReply reply;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (reply.note != null) _Note(reply),
      if (reply.footer case final footer?)
        Padding(
          padding: const EdgeInsets.only(top: FcSpace.x2),
          child: NaturalText(
            footer,
            style: context.type.footnote.copyWith(
              color: context.colors.textSecondary,
            ),
          ),
        ),
    ],
  );
}

class _Note extends StatelessWidget {
  const _Note(this.reply);

  final FcReply reply;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: FcSpace.x2),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: FcSpace.x1,
      children: [
        WholeWords(
          reply.note!,
          style: context.type.footnote.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        if (reply.noteAction case final action?)
          FcButton(
            label: action,
            kind: FcButtonKind.plain,
            size: FcButtonSize.small,
            tint: AgentTint.of(context),
            onPressed: reply.onNoteAction,
          ),
      ],
    ),
  );
}
