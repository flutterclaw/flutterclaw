import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

enum LinkStage {
  /// Nobody has been asked yet.
  apart,

  /// Something is going on.
  reaching,

  /// The machine is there and has not let this phone in.
  near,

  joined,
}

/// This phone, a machine, and what is between them. The one picture of the way
/// to a machine; the text next to it says the same.
class LinkArt extends StatelessWidget {
  const LinkArt({
    required this.stage,
    this.machineIcon = FcIcon.computer,
    super.key,
  });

  final LinkStage stage;
  final FcIcon machineIcon;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final wings = colors.hue(AgentHue.wing).orb;
    final done = colors.tone(FcTone.success);
    return ExcludeSemantics(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FcEmblem(
            FcIcon.phone,
            isSmall: true,
            isLit: stage != LinkStage.apart,
          ),
          SizedBox(
            width: 88,
            child: Center(
              child: switch (stage) {
                LinkStage.reaching => FcSpinner(size: 28, color: colors.accent),
                LinkStage.joined => DecoratedBox(
                  decoration: ShapeDecoration(
                    color: done.container,
                    shape: const CircleBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(FcSpace.x2),
                    child: FcIconView(
                      FcIcon.check,
                      size: 20,
                      color: done.onContainer,
                    ),
                  ),
                ),
                LinkStage.apart || LinkStage.near => Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: FcSpace.x2,
                  children: [
                    for (final color in wings)
                      _Dot(
                        color: stage == LinkStage.apart
                            ? colors.textTertiary
                            : color,
                      ),
                  ],
                ),
              },
            ),
          ),
          FcEmblem(
            machineIcon,
            isSmall: true,
            isLit: stage == LinkStage.joined,
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: color, shape: const CircleBorder()),
    child: const SizedBox.square(dimension: FcSpace.x2),
  );
}
