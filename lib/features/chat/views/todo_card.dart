import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// The plan of the agent. Folds to one line when all of it is done.
class TodoCard extends StatefulWidget {
  const TodoCard(this.list, {required this.isAtWork, super.key});

  final TodoList list;

  /// Otherwise nothing is in progress, whatever the list says.
  final bool isAtWork;

  @override
  State<TodoCard> createState() => _TodoCardState();
}

class _TodoCardState extends State<TodoCard> {
  /// What the user has chosen. Null leaves it to the state of the list.
  bool? get _choice => _memory?[_key] as bool? ?? _isOpen;
  bool? _isOpen;

  /// Survives when the card is scrolled away.
  Map<Object, Object>? get _memory => FcTranscript.memoryOf(context);
  Object get _key => 'plan ${widget.list.id}';

  void _toggle({required bool isOpen}) {
    FcTranscript.keepStill(context);
    _memory?[_key] = !isOpen;
    setState(() => _isOpen = !isOpen);
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final words = context.words;
    final colors = context.colors;
    final entries = widget.list.entries;
    final counted = entries.where((entry) => entry.state != .cancelled);
    final done = counted.where((entry) => entry.state == .done).length;
    final isOpen = _choice ?? done < counted.length;
    return FcCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Semantics(
              button: true,
              expanded: isOpen,
              onTap: () => _toggle(isOpen: isOpen),
              child: TappableSurface(
                color: colors.raised.withValues(alpha: 0),
                radius: fc.shape.card,
                onTap: () => _toggle(isOpen: isOpen),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: fc.target),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FcSpace.x4,
                      vertical: FcSpace.x3,
                    ),
                    child: Row(
                      spacing: FcSpace.x2,
                      children: [
                        // The count goes below the title when the text is large.
                        Expanded(
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: FcSpace.x2,
                            children: [
                              WholeWords(
                                words.chatTodo,
                                style: fc.type.headline.copyWith(
                                  color: colors.text,
                                ),
                              ),
                              WholeWords(
                                words.chatTodoDone(done, counted.length),
                                style: fc.type.callout.copyWith(
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FcIconView(
                          isOpen ? FcIcon.up : FcIcon.down,
                          size: context.fc.isApple ? 14 : 18,
                          color: colors.textTertiary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (isOpen)
            // One stop for a screen reader, after the title.
            Semantics(
              container: true,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(
                  start: FcSpace.x4,
                  end: FcSpace.x4,
                  bottom: FcSpace.x4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: FcSpace.x2,
                  children: [
                    for (final entry in entries)
                      _Entry(entry, isAtWork: widget.isAtWork),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry(this.entry, {required this.isAtWork});

  final TodoEntry entry;
  final bool isAtWork;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final colors = context.colors;
    final state = entry.state == .active && !isAtWork
        ? TodoState.open
        : entry.state;
    final label = switch (state) {
      TodoState.open => words.chatTodoOpen,
      TodoState.active => words.chatTodoActive,
      TodoState.done => words.appDone,
      TodoState.cancelled => words.chatTodoDropped,
    };
    final style = context.type.callout;
    return Semantics(
      label: '${entry.text}, $label',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: FcSpace.x3,
        children: [
          // In the middle of the first line.
          SizedBox(
            height: MediaQuery.textScalerOf(context)
                .scale(style.fontSize! * style.height!),
            child: Center(widthFactor: 1, child: _Mark(state)),
          ),
          Expanded(
            child: NaturalText(
              entry.text,
              style: style.copyWith(
                color: switch (state) {
                  TodoState.active || TodoState.open => colors.text,
                  TodoState.done || TodoState.cancelled => colors.textSecondary,
                },
                decoration: state == .cancelled
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// An empty ring, a ring with a dot, a check or a cross.
class _Mark extends StatelessWidget {
  const _Mark(this.state);

  final TodoState state;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    // Like the symbols of the steps next to it.
    final size = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: 1.6)
        .scale(18);
    final tint = AgentTint.of(context).solid;
    return SizedBox.square(
      dimension: size,
      child: switch (state) {
        TodoState.done => FcIconView(
          FcIcon.done,
          size: size,
          color: colors.tone(FcTone.success).ink,
        ),
        TodoState.cancelled => FcIconView(
          FcIcon.close,
          size: size,
          color: colors.textTertiary,
        ),
        TodoState.open => _ring(colors.textTertiary),
        TodoState.active => _ring(
          tint,
          dot: ShapeDecoration(shape: const CircleBorder(), color: tint),
        ),
      },
    );
  }

  static Widget _ring(Color color, {Decoration? dot}) => Padding(
    padding: const EdgeInsets.all(1),
    child: DecoratedBox(
      decoration: ShapeDecoration(
        shape: CircleBorder(side: BorderSide(color: color, width: 1.5)),
      ),
      child: dot == null
          ? null
          : Padding(
              padding: const EdgeInsets.all(FcSpace.x1),
              child: DecoratedBox(decoration: dot),
            ),
    ),
  );
}
