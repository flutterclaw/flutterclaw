import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

/// A model that takes over. Its place is said by a number, and changed by a menu
/// that everybody can reach.
class FallbackRow extends StatelessWidget {
  const FallbackRow({
    required this.position,
    required this.name,
    required this.onUp,
    required this.onDown,
    required this.onRemove,
    super.key,
  });

  final int position;
  final String name;

  /// Null at the ends of the list.
  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final remove = FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      section: 1,
      onSelected: onRemove,
    );
    return FcSwipe(
      trailing: [remove],
      child: FcRow(
        leading: WholeWords(
          words.number(position),
          style: context.type.headline.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        title: name,
        trailing: FcIconButton(
          icon: FcIcon.more,
          quiet: true,
          label: words.agentsFallbackChange(name),
          onPressed: null,
          menu: [
            if (onUp != null)
              FcAction(
                label: words.agentsFallbackUp,
                icon: FcIcon.moveUp,
                onSelected: onUp,
              ),
            if (onDown != null)
              FcAction(
                label: words.agentsFallbackDown,
                icon: FcIcon.down,
                onSelected: onDown,
              ),
            remove,
          ],
        ),
      ),
    );
  }
}
