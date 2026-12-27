import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../../foundation/icons.dart';
import '../../foundation/metrics.dart';
import '../../foundation/theme.dart';
import '../strings.dart';
import 'direction.dart';
import 'view.dart';

/// The marker hangs in its own column; lines and nested blocks align with the
/// text after it.
class MarkdownListItem extends StatelessWidget {
  const MarkdownListItem(
    this.item, {
    required this.number,
    required this.depth,
    required this.style,
    super.key,
  });

  final md.Element item;
  final int? number;
  final int depth;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final direction = textDirectionOf(
      item.textContent,
      Directionality.of(context),
    );
    final scaler = MediaQuery.textScalerOf(context);
    final checked = _checked(item);
    final size = style.fontSize!;
    final Widget marker;
    if (checked != null) {
      marker = _Check(checked: checked, style: style);
    } else if (number != null) {
      marker = _MarkerText(
        '$number.',
        style: style.copyWith(
          color: context.colors.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    } else {
      marker = _MarkerText(
        depth == 0 ? '•' : '–',
        style: style.copyWith(color: context.colors.textSecondary),
      );
    }
    // Wide enough for two digits, so that the text does not move when the list
    // reaches its tenth item.
    final width = scaler.scale(
      number == null || checked != null ? size : size * 1.35,
    );
    return Directionality(
      textDirection: direction,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: width),
            child: Align(
              alignment: number != null && checked == null
                  ? AlignmentDirectional.topEnd
                  : AlignmentDirectional.topStart,
              widthFactor: 1,
              heightFactor: 1,
              child: marker,
            ),
          ),
          SizedBox(width: checked != null ? FcSpace.x2 : 6),
          Expanded(
            child: MarkdownNodes(
              item.children ?? const [],
              style: style,
              depth: depth + 1,
            ),
          ),
        ],
      ),
    );
  }

  /// Null for an item without a box.
  static bool? _checked(md.Element item) {
    if (item.attributes['class'] != 'task-list-item') return null;
    md.Element? find(List<md.Node> nodes) {
      for (final node in nodes.whereType<md.Element>()) {
        if (node.tag == 'input') return node;
        if (node.tag == 'p') return find(node.children ?? const []);
      }
      return null;
    }

    return find(item.children ?? const [])?.attributes.containsKey('checked');
  }
}

class _MarkerText extends StatelessWidget {
  const _MarkerText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => RichText(
    text: TextSpan(text: text, style: style),
    textScaler: MediaQuery.textScalerOf(context),
    selectionRegistrar: SelectionContainer.maybeOf(context),
    selectionColor: AgentTint.of(context).solid.withValues(alpha: 0.25),
  );
}

/// The box of a task. It shows a state; it cannot be tapped.
class _Check extends StatelessWidget {
  const _Check({required this.checked, required this.style});

  final bool checked;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    final words = context.chatStrings;
    final tint = AgentTint.of(context);
    final size = MediaQuery.textScalerOf(context).scale(style.fontSize!);
    return Semantics(
      label: checked ? words.checked : words.unchecked,
      child: SizedBox(
        height: size * style.height!,
        child: Center(
          widthFactor: 1,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: checked ? tint.solid : null,
              shape: fc.shape.rounded(
                size * 0.28,
                side: checked
                    ? BorderSide.none
                    : BorderSide(color: fc.colors.outline, width: 1.5),
              ),
            ),
            child: SizedBox.square(
              dimension: size,
              child: checked
                  ? FcIconView(
                      FcIcon.check,
                      size: size * 0.75,
                      color: tint.onSolid,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
