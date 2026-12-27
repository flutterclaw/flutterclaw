import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/tappable.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/palette.dart';
import '../../foundation/theme.dart';
import '../attachments/attachment.dart';
import '../attachments/grid.dart';
import '../markdown/direction.dart';
import '../selection.dart';
import '../strings.dart';
import '../transcript/transcript.dart';
import 'copy.dart';
import 'frame.dart';

/// Where a message of the user is.
enum FcSendState {
  /// In the outbox until the machine can be reached.
  waiting,

  /// On its way. Says so only when it takes longer than a moment.
  sending,
  sent,

  /// It did not arrive. Nothing is sent again by itself.
  failed,

  /// The connection broke before the machine confirmed it.
  unsure,
}

/// What the user wrote, tinted with the color of the agent, at the end of the
/// line and at most 78 % as wide as the column.
class FcUserBubble extends StatefulWidget {
  const FcUserBubble({
    required this.text,
    this.attachments = const [],
    this.onOpen,
    this.quote,
    this.state = FcSendState.sent,
    this.edited = false,
    this.time,
    this.actions = const [],
    this.onRetry,
    this.retryLabel,
    this.problem,
    this.onEdit,
    this.onDiscard,
    this.id,
    super.key,
  });

  /// May be empty if there are [attachments]. Shown as it was written.
  final String text;
  final List<FcAttachment> attachments;
  final ValueChanged<FcAttachment>? onOpen;

  /// The passage this answers.
  final String? quote;

  final FcSendState state;
  final bool edited;

  /// Shown on a tap.
  final String? time;

  /// Entries of the menu, between "Copy" and "Select text".
  final List<FcAction> actions;

  // What a message that has not arrived offers.
  final VoidCallback? onRetry;

  /// Names [onRetry] where the user agrees to something with it.
  final String? retryLabel;
  final VoidCallback? onEdit;
  final VoidCallback? onDiscard;

  /// Why it has not arrived, or what the machine wants to know first. Stands
  /// before the buttons that answer it.
  final String? problem;

  /// Remembers inside of a transcript whether a long text is shown in full.
  final Object? id;

  @override
  State<FcUserBubble> createState() => _FcUserBubbleState();
}

class _FcUserBubbleState extends State<FcUserBubble> {
  /// Lines of a long text that are shown before "Show all".
  static const _lines = 12;

  late var _all = FcTranscript.memoryOf(context)?[_key] == true;
  var _selecting = false;

  Object? get _key => widget.id == null ? null : ('all', widget.id);

  bool get _isLong =>
      widget.text.length > 900 ||
      '\n'.allMatches(widget.text).length > _lines + 2;

  void _toggle() {
    FcTranscript.keepStill(context);
    setState(() => _all = !_all);
    if (_key case final key?) FcTranscript.memoryOf(context)?[key] = _all;
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final tint = AgentTint.of(context);
    final words = context.chatStrings;
    final hasText = widget.text.isNotEmpty;
    final cut = _isLong && !_all && !_selecting;

    final bubble = DecoratedBox(
      decoration: ShapeDecoration(
        color: tint.container,
        shape: fc.shape.rounded(
          fc.shape.bubble,
          side: fc.colors.highContrast
              ? BorderSide(color: tint.solid)
              : BorderSide.none,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.quote case final quote?)
              _Quote(quote, color: tint.onContainer, bar: tint.solid),
            Text(
              widget.text,
              maxLines: cut ? _lines : null,
              overflow: cut ? TextOverflow.fade : null,
              textDirection: textDirectionOf(
                widget.text,
                Directionality.of(context),
              ),
              style: fc.type.body.copyWith(color: tint.onContainer),
              semanticsLabel: '${words.you}: ${widget.text}',
            ),
            if (_isLong && !_selecting)
              Semantics(
                container: true,
                button: true,
                child: TappableSurface(
                  color: tint.container,
                  radius: FcSpace.x2,
                  onTap: _toggle,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 2),
                    child: Text(
                      cut ? words.showAll : words.showLess,
                      style: fc.type.callout.copyWith(
                        color: tint.solid,
                        fontWeight: fc.type.button.fontWeight,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    final files = FcAttachmentGrid(
      attachments: widget.attachments,
      onOpen: widget.onOpen,
      alignment: AlignmentDirectional.centerEnd,
    );

    return FractionallySizedBox(
      widthFactor: 0.78,
      alignment: AlignmentDirectional.centerEnd,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (hasText && widget.attachments.isNotEmpty) files,
          if (hasText || widget.attachments.isNotEmpty)
            MessageFrame(
              atEnd: true,
              radius: fc.shape.bubble,
              time: widget.time,
              menu: !_selecting,
              actions: [
                if (hasText) copyAction(context, () => widget.text),
                ...widget.actions,
                if (hasText)
                  FcAction(
                    label: words.selectText,
                    icon: FcIcon.selectText,
                    section: 1,
                    onSelected: () => setState(() => _selecting = true),
                  ),
              ],
              below: _status(context),
              child: hasText
                  ? FcSelectable(
                      selecting: _selecting,
                      onDone: () => setState(() => _selecting = false),
                      child: bubble,
                    )
                  : files,
            )
          else
            ?_status(context),
        ],
      ),
    );
  }

  Widget? _status(BuildContext context) {
    final words = context.chatStrings;
    return switch (widget.state) {
      FcSendState.sent => widget.edited ? _Note(text: words.edited) : null,
      FcSendState.sending => _Sending(text: words.sending),
      FcSendState.waiting => _Problem(
        icon: FcIcon.waiting,
        text: words.waiting,
        actions: _repairs(words, retry: null),
      ),
      FcSendState.failed => _Problem(
        icon: FcIcon.failed,
        failed: true,
        text: words.notSent,
        reason: widget.problem,
        actions: _repairs(words, retry: widget.retryLabel ?? words.retry),
      ),
      FcSendState.unsure => _Problem(
        icon: FcIcon.question,
        text: words.maybeSent,
        reason: widget.problem,
        actions: _repairs(words, retry: widget.retryLabel ?? words.sendAgain),
      ),
    };
  }

  List<(String, VoidCallback)> _repairs(
    FcChatStrings words, {
    required String? retry,
  }) => [
    if (retry != null)
      if (widget.onRetry case final onRetry?) (retry, onRetry),
    if (widget.onEdit case final onEdit?) (words.edit, onEdit),
    if (widget.onDiscard case final onDiscard?) (words.discard, onDiscard),
  ];
}

/// The passage that a message answers.
class _Quote extends StatelessWidget {
  const _Quote(this.text, {required this.color, required this.bar});

  final String text;
  final Color color;
  final Color bar;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 6, top: 2),
    padding: const EdgeInsetsDirectional.only(start: 10),
    decoration: BoxDecoration(
      border: BorderDirectional(start: BorderSide(color: bar, width: 2)),
    ),
    child: Text(
      text,
      textDirection: textDirectionOf(text, Directionality.of(context)),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: context.type.callout.copyWith(color: color),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: FcSpace.x1),
    child: Text(
      text,
      style: context.type.footnote.copyWith(
        color: context.colors.textSecondary,
      ),
    ),
  );
}

/// Shown only when sending takes long enough to be noticed.
class _Sending extends StatefulWidget {
  const _Sending({required this.text});

  final String text;

  @override
  State<_Sending> createState() => _SendingState();
}

class _SendingState extends State<_Sending> {
  Timer? _timer;
  var _shown = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? _Note(text: widget.text) : const SizedBox.shrink();
}

/// Why a message has not arrived, and what can be done. The buttons go below the
/// words together when there is no room.
class _Problem extends StatelessWidget {
  const _Problem({
    required this.icon,
    required this.text,
    required this.actions,
    this.reason,
    this.failed = false,
  });

  final FcIcon icon;
  final String text;
  final String? reason;
  final List<(String, VoidCallback)> actions;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ink = failed ? colors.tone(FcTone.danger).ink : colors.textSecondary;
    final style = context.type.footnote.copyWith(color: ink);
    final buttons = Wrap(
      alignment: WrapAlignment.end,
      children: [
        for (final (label, onPressed) in actions)
          FcButton(
            label: label,
            kind: FcButtonKind.plain,
            size: FcButtonSize.small,
            tint: AgentTint.of(context),
            onPressed: onPressed,
          ),
      ],
    );
    final says = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: FcSpace.x1,
            children: [
              FcIconView(
                icon,
                size: MediaQuery.textScalerOf(context).scale(15),
                color: ink,
              ),
              Flexible(child: Text(text, style: style)),
            ],
          ),
        ),
        if (reason == null) buttons,
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: switch (reason) {
        null => says,
        final reason => Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            says,
            Text(
              reason,
              textAlign: TextAlign.end,
              style: style.copyWith(color: colors.text),
            ),
            buttons,
          ],
        ),
      },
    );
  }
}
