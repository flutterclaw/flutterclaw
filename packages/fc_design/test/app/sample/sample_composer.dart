import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

/// Stands in for the composer of a chat, in its size.
class SampleComposer extends StatelessWidget {
  const SampleComposer({required this.hint, this.focusNode, super.key});

  final String hint;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final tint = AgentTint.of(context);
    return Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.column),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            FcSpace.x4,
            FcSpace.x2,
            FcSpace.x4,
            FcSpace.x2,
          ),
          child: FcGlassSurface(
            child: SizedBox(
              height: 56,
              child: Row(
                children: [
                  const SizedBox(width: 6),
                  SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: FcIconView(
                        FcIcon.add,
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      hint,
                      maxLines: 1,
                      style: context.type.body.copyWith(
                        color: colors.textTertiary,
                      ),
                    ),
                  ),
                  SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: tint.solid,
                          shape: BoxShape.circle,
                        ),
                        child: FcIconView(
                          FcIcon.talk,
                          size: 20,
                          color: tint.onSolid,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
