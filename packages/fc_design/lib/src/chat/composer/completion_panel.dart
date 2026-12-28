import 'package:flutter/widgets.dart';

import '../../controls/tappable.dart';
import '../../foundation/direction.dart';
import '../../foundation/icons.dart';
import '../../foundation/large_text.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'completion.dart';

/// The list above the composer. The keyboard stays with the text; [selected] is what
/// Enter takes.
class CompletionPanel extends StatefulWidget {
  const CompletionPanel({
    required this.completions,
    required this.selected,
    required this.onChoose,
    super.key,
  });

  final List<FcCompletion> completions;
  final int selected;
  final ValueChanged<FcCompletion> onChoose;

  @override
  State<CompletionPanel> createState() => _CompletionPanelState();
}

class _CompletionPanelState extends State<CompletionPanel> {
  final _selectedKey = GlobalKey();

  @override
  void didUpdateWidget(CompletionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _selectedKey.currentContext;
      if (row == null || !row.mounted) return;
      final scroll = Scrollable.of(row).position;
      final box = row.findRenderObject()!;
      for (final policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        scroll.ensureVisible(box, alignmentPolicy: policy);
      }
    }, debugLabel: 'CompletionPanel.reveal');
  }

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final all = widget.completions;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: context.chatStrings.suggestions,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: fc.colors.raised,
          shape: fc.shape.rounded(
            fc.shape.card,
            side: fc.isApple || fc.colors.highContrast
                ? hairline(context)
                : BorderSide.none,
          ),
          shadows: [
            BoxShadow(
              color: fc.colors.shadow,
              blurRadius: FcSpace.x6,
              offset: const Offset(0, FcSpace.x2),
            ),
          ],
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: fc.shape.rounded(fc.shape.card)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(FcSpace.x1),
            // The best is next to the text and to the thumb.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, one) in all.indexed) ...[
                  if (one.section case final section?
                      when index == 0 || all[index - 1].section != section)
                    _Section(section),
                  _Row(
                    key: index == widget.selected ? _selectedKey : null,
                    completion: one,
                    selected: index == widget.selected,
                    onTap: () => widget.onChoose(one),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        FcSpace.x3,
        FcSpace.x2,
        FcSpace.x3,
        FcSpace.x1,
      ),
      child: Text(
        title,
        style: context.type.footnote.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.completion,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final FcCompletion completion;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final colors = fc.colors;
    return MergeSemantics(
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        onTap: onTap,
        // The keyboard stays with the text.
        child: ExcludeFocus(
          child: TappableSurface(
            color: selected
                ? (fc.isApple ? colors.fill : colors.pressed)
                : colors.raised.withValues(alpha: 0),
            radius: FcShape.inner(fc.shape.card, FcSpace.x1),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: fc.target),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FcSpace.x3,
                  vertical: 6,
                ),
                child: Row(
                  spacing: FcSpace.x3,
                  children: [
                    if (completion.icon case final icon?)
                      FcIconView(
                        icon,
                        size: symbolSize(context, 20),
                        color: AgentTint.of(context).solid,
                      ),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // The slash of a command stands before it in every
                          // language.
                          NaturalText(
                            completion.label,
                            style: fc.type.callout.copyWith(
                              color: colors.text,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          if (completion.detail case final detail?)
                            Text(
                              detail,
                              maxLines: linesFor(context, 1),
                              overflow: TextOverflow.ellipsis,
                              style: fc.type.footnote.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
