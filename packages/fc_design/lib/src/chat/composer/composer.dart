import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app/focus_order.dart';
import '../../app/native/glass_surface.dart';
import '../../controls/action.dart';
import '../../controls/button.dart';
import '../../controls/focus_mark.dart';
import '../../controls/haptics.dart';
import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/motion.dart';
import '../../foundation/theme.dart';
import '../../material/motion.dart';
import '../attachments/attachment.dart';
import '../quiet.dart';
import '../strings.dart';
import 'audience_line.dart';
import 'completing.dart';
import 'completion.dart';
import 'controller.dart';
import 'dictation.dart';
import 'dock.dart';
import 'field.dart';
import 'gauge.dart';
import 'keys.dart';
import 'layout.dart';
import 'look.dart';
import 'paste_menu.dart';
import 'pill.dart';
import 'role.dart';
import 'round_button.dart';
import 'tray.dart';

export 'role.dart' show FcSendMode;

/// Where the user writes: one capsule with a plus, the text, and one round button that
/// talks, sends or stops.
///
/// Belongs into `FcPage.bottom`. At the end of a chat it floats over the messages, so it
/// is as wide as their column. Enter sends on a hardware keyboard and Shift with Enter
/// begins a line; with Control or Command it sends after the current work. Escape
/// stops the agent.
class FcComposer extends StatefulWidget {
  const FcComposer({
    required this.controller,
    required this.hint,
    required this.onSend,
    this.working = false,
    this.canSteer = true,
    this.canQueue = true,
    this.onStop,
    this.onTalk,
    this.onDictate,
    this.dictation,
    this.add = const [],
    this.pill,
    this.gauge,
    this.complete,
    this.onLongPaste,
    this.onPaste,
    this.canPaste,
    this.onInsertContent,
    this.onOpenAttachment,
    this.above = const [],
    this.audience,
    this.autofocus = false,
    this.enterSends = true,
    super.key,
  });

  final FcComposerController controller;

  /// "Ask Molty anything", "Answer Molty".
  final String hint;

  /// The composer is empty afterwards. If it cannot be sent, the app gives the draft
  /// back through the controller.
  final void Function(FcDraft draft, FcSendMode mode) onSend;

  /// Whether the agent works in this chat.
  final bool working;

  /// Whether what is written now can reach the agent while it works. Otherwise it is
  /// queued.
  final bool canSteer;

  /// Whether a message can wait until the agent has finished. Otherwise there is
  /// only one way to send.
  final bool canQueue;

  /// Null if the work cannot be stopped from here.
  final VoidCallback? onStop;

  /// Begins a spoken conversation. Null hides it.
  final VoidCallback? onTalk;

  /// Begins to write down what is said. Null hides it.
  final VoidCallback? onDictate;

  /// Set while that goes on.
  final FcDictation? dictation;

  /// The menu of the plus: photos, camera, files, location, commands.
  final List<FcAction> add;

  /// Model and effort, below the text.
  final FcComposerPill? pill;

  /// Next to the round button, also while nobody writes.
  final FcComposerGauge? gauge;

  /// Finds commands and mentions.
  final FcComplete? complete;

  /// Turns a long text into a file that waits in the composer. Null, or null as the
  /// answer, leaves it in the text.
  final FcAttachment? Function(String text)? onLongPaste;

  /// Asked before text is pasted, with Command V or Control V or from the menu of the
  /// field: whether it has taken something else, like a picture.
  final Future<bool> Function()? onPaste;

  /// Asked when that menu opens: whether [onPaste] would take something. It must not
  /// read what was copied, or the system asks the user before they want to paste.
  /// Without it the menu offers only text.
  final Future<bool> Function()? canPaste;

  /// A picture from the keyboard of Android.
  final ValueChanged<KeyboardInsertedContent>? onInsertContent;

  /// Shows a waiting picture or file.
  final ValueChanged<FcAttachment>? onOpenAttachment;

  /// Lines above it, from the top: connection, queue, helpers.
  final List<Widget> above;

  /// Who gets the answer, if others can. It stands directly above the text and
  /// stays when there is no room for the lines of [above].
  final FcAudience? audience;
  final bool autofocus;

  /// Whether Enter on a hardware keyboard sends. Otherwise it begins a line, and
  /// Control or Command with Enter sends.
  final bool enterSends;

  @override
  State<FcComposer> createState() => _FcComposerState();
}

class _FcComposerState extends State<FcComposer> {
  /// A second tap on send would hit the stop that takes its place.
  static const _guard = Duration(milliseconds: 700);

  final _completing = GlobalKey<CompletingState>();
  late final _longPaste = LongPaste(_takePaste);
  late var _look = ComposerLook(widget.controller);
  Timer? _guarding;

  /// Whether the field or one of the buttons has the focus of a hardware keyboard.
  bool _hasFocus = false;

  FcDraft get _draft => widget.controller.draft;

  bool get _canSend =>
      !_draft.isEmpty &&
      _draft.attachments.every(
        (one) => one.progress == null && one.failure == null,
      );

  @override
  void didUpdateWidget(FcComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    _look.dispose();
    _look = ComposerLook(widget.controller);
  }

  @override
  void dispose() {
    _look.dispose();
    _guarding?.cancel();
    super.dispose();
  }

  void _send([FcSendMode? mode]) {
    if (!_canSend || _guarding != null) return;
    final draft = _draft;
    FcHaptics.sent();
    setState(() {
      _guarding = Timer(_guard, () => setState(() => _guarding = null));
    });
    widget.controller.clear();
    widget.onSend(
      draft,
      !widget.working
          ? FcSendMode.now
          : mode ?? (widget.canSteer ? FcSendMode.steer : FcSendMode.queue),
    );
  }

  bool _takePaste(String text) {
    final attachment = widget.onLongPaste?.call(text);
    if (attachment == null) return false;
    // The field is about to take what is left.
    scheduleMicrotask(() {
      if (mounted) widget.controller.attach(attachment);
    });
    return true;
  }

  Future<void> _paste(VoidCallback asText) async {
    if (await widget.onPaste?.call() ?? false) return;
    if (mounted) asText();
  }

  Widget _menu(BuildContext context, EditableTextState field) =>
      PasteMenu(field, paste: _paste, canPaste: widget.canPaste);

  @override
  Widget build(BuildContext context) {
    final dictation = widget.dictation;
    return ComposerFrame(
      above: widget.above,
      audience: widget.audience,
      builder: (context, room, {required isLow}) => Completing(
        key: _completing,
        text: widget.controller.text,
        focusNode: widget.controller.focusNode,
        complete: widget.complete,
        onSend: _send,
        child: FocusMark(
          isWhole: true,
          shape: context.fc.shape.rounded(context.fc.shape.composer),
          gap: MaterialOutline.inside,
          child: FcGlassSurface(
            child: ComposerKeys(
              controller: widget.controller,
              enterSends: widget.enterSends,
              complete: (event) =>
                  _completing.currentState?.handle(event) ?? false,
              onSend: ({required after}) =>
                  _send(after ? FcSendMode.queue : null),
              onStop: widget.working ? widget.onStop : null,
              child: Stack(
                children: [
                  // Keeps its text and the keyboard below the dictation.
                  Visibility(
                    visible: dictation == null,
                    maintainState: true,
                    maintainAnimation: true,
                    maintainSize: true,
                    child: ExcludeFocus(
                      excluding: dictation != null,
                      // Around the text and the buttons it is still the
                      // field for whoever touches it.
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: widget.controller.focusNode.requestFocus,
                        child: Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onFocusChange: (has) =>
                              setState(() => _hasFocus = has),
                          child: FocusTraversalGroup(
                            policy: OrderedTraversalPolicy(
                              requestFocusCallback: FcFocusOrder.move,
                            ),
                            child: _capsule(room, isLow: isLow),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (dictation != null) DictationView(dictation),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// From here on a wide capsule shows its buttons before anybody has touched it.
  static const double _roomAtRest = 360;

  Widget _capsule(double room, {required bool isLow}) => ListenableBuilder(
    listenable: _look,
    builder: (context, _) {
      final hasTools = widget.pill != null || widget.onDictate != null;
      final stacked =
          hasTools &&
          !isLow &&
          (widget.controller.focusNode.hasFocus ||
              // The buttons would go away from under the Tab key.
              _hasFocus ||
              !_draft.isEmpty ||
              // What appears only with the keyboard cannot be found without sight.
              MediaQuery.accessibleNavigationOf(context) ||
              // Next to two buttons there is room for one large word. The hint
              // of iOS shrinks instead, so that the page is not covered.
              (!context.fc.isApple &&
                  MediaQuery.textScalerOf(context).scale(10) > 13) ||
              // On a phone on its side they would hide half of the page.
              FcWidth.of(context) >= FcWidth.medium && room >= _roomAtRest);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusTraversalOrder(
            order: const NumericFocusOrder(-1),
            child: ComposerTray(
              controller: widget.controller,
              onOpen: widget.onOpenAttachment,
            ),
          ),
          Flexible(
            child: SpringBuilder(
              value: stacked ? 1 : 0,
              move: FcMove.regular,
              builder: (context, open, _) => ComposerLayout(
                open: open,
                stacked: stacked,
                room: room,
                line: ComposerField.lineHeight(context),
                field: _field(),
                plus: _plus(context),
                tools: hasTools && open > 0.01
                    ? Opacity(
                        opacity: ((open - 0.4) / 0.6).clamp(0, 1),
                        child: _tools(context),
                      )
                    : null,
                button: switch (widget.gauge) {
                  final gauge? => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [ComposerGauge(gauge), _button(context)],
                  ),
                  null => _button(context),
                },
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _field() => Actions(
    actions: {if (widget.onPaste != null) PasteTextIntent: PasteFirst(_paste)},
    // Without a place of its own the field would be the whole capsule for a
    // screen reader, with the buttons inside of it.
    child: Semantics(
      container: true,
      child: ComposerField(
        controller: widget.controller,
        hint: widget.hint,
        autofocus: widget.autofocus,
        menu: _menu,
        formatters: [if (widget.onLongPaste != null) _longPaste],
        insertion: widget.onInsertContent == null
            ? null
            : ContentInsertionConfiguration(
                onContentInserted: widget.onInsertContent!,
              ),
      ),
    ),
  );

  /// The other way to send, for the plus and for a long press on send.
  List<FcAction> _ways(BuildContext context, {int section = 0}) {
    final words = context.chatStrings;
    if (!widget.working || !_canSend || !widget.canSteer || !widget.canQueue) {
      return const [];
    }
    return [
      FcAction(
        label: words.steerNow,
        icon: FcIcon.steer,
        section: section,
        onSelected: () => _send(FcSendMode.steer),
      ),
      FcAction(
        label: words.sendAfterThis,
        icon: FcIcon.queue,
        section: section,
        onSelected: () => _send(FcSendMode.queue),
      ),
    ];
  }

  Widget _plus(BuildContext context) {
    final menu = [...widget.add, ..._ways(context, section: 1000).skip(1)];
    return FcIconButton(
      icon: FcIcon.add,
      label: context.chatStrings.add,
      tint: quietTint(context.colors),
      onPressed: null,
      menu: menu,
    );
  }

  Widget _tools(BuildContext context) => Row(
    children: [
      if (widget.pill case final pill?)
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: ComposerPill(pill),
          ),
        )
      else
        const Spacer(),
      if (widget.onDictate case final onDictate?)
        FcIconButton(
          icon: FcIcon.mic,
          label: context.chatStrings.dictate,
          tint: quietTint(context.colors),
          onPressed: onDictate,
        ),
    ],
  );

  Widget _button(BuildContext context) {
    final words = context.chatStrings;
    final (role, enabled) = composerRole(
      hasDraft: !_draft.isEmpty,
      canSend: _canSend,
      working: widget.working,
      canStop: widget.onStop != null,
      canTalk: widget.onTalk != null,
      guarded: _guarding != null,
    );
    return RoundButton(
      icon: switch (role) {
        ComposerRole.talk => FcIcon.talk,
        ComposerRole.send => FcIcon.send,
        ComposerRole.stop => FcIcon.stop,
      },
      label: switch (role) {
        ComposerRole.talk => words.talk,
        ComposerRole.send => words.send,
        ComposerRole.stop => words.stop,
      },
      hint: role == ComposerRole.send && widget.working && widget.canSteer
          ? words.sendSteers
          : null,
      menu: role == ComposerRole.send ? _ways(context) : const [],
      quiet: role == ComposerRole.stop,
      onPressed: !enabled
          ? null
          : switch (role) {
              ComposerRole.talk => widget.onTalk,
              ComposerRole.send => _send,
              ComposerRole.stop => widget.onStop,
            },
    );
  }
}
