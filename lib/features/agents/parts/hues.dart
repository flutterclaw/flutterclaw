import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../words/words.dart';

extension HueWords on Words {
  String hue(AgentHue hue) => switch (hue) {
    AgentHue.wing => agentsHueWing,
    AgentHue.coral => agentsHueCoral,
    AgentHue.tangerine => agentsHueTangerine,
    AgentHue.lime => agentsHueLime,
    AgentHue.leaf => agentsHueLeaf,
    AgentHue.lagoon => agentsHueLagoon,
    AgentHue.sky => agentsHueSky,
    AgentHue.cobalt => agentsHueCobalt,
    AgentHue.orchid => agentsHueOrchid,
    AgentHue.graphite => agentsHueGraphite,
  };
}

/// In the order in which new agents get them. Red comes late, because it looks
/// like trouble on a button.
const List<AgentHue> _forNewAgents = [
  AgentHue.lagoon,
  AgentHue.orchid,
  AgentHue.tangerine,
  AgentHue.leaf,
  AgentHue.cobalt,
  AgentHue.sky,
  AgentHue.wing,
  AgentHue.lime,
  AgentHue.coral,
  AgentHue.graphite,
];

/// The color of a new agent, as different as possible from those that are
/// [taken].
AgentHue freshHue(Set<int> taken) => _forNewAgents.firstWhere(
  (hue) => !taken.contains(hue.index),
  orElse: () => _forNewAgents.first,
);

/// The colors an agent can have, as small orbs.
class HuePicker extends StatelessWidget {
  const HuePicker({required this.value, required this.onChanged, super.key});

  final AgentHue value;
  final ValueChanged<AgentHue> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: context.words.agentsColor,
    child: LayoutBuilder(
      builder: (context, constraints) {
        // One row, or two of the same length.
        final target = context.fc.target;
        final columns = constraints.maxWidth >= target * 10 ? 10 : 5;
        final width = (constraints.maxWidth / columns).clamp(
          target,
          target * 1.5,
        );
        return Center(
          heightFactor: 1,
          child: SizedBox(
            width: width * columns,
            child: Wrap(
              children: [
                for (final hue in AgentHue.values)
                  SizedBox(
                    width: width,
                    height: target + FcSpace.x1,
                    child: _Hue(
                      hue: hue,
                      isChosen: hue == value,
                      onTap: () => onChanged(hue),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _Hue extends StatelessWidget {
  const _Hue({required this.hue, required this.isChosen, required this.onTap});

  static const double _orb = 30;

  final AgentHue hue;
  final bool isChosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fc = context.fc;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            onTap();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        inMutuallyExclusiveGroup: true,
        checked: isChosen,
        label: context.words.hue(hue),
        onTap: onTap,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () {
            if (!isChosen) FcHaptics.selection();
            onTap();
          },
          child: Center(
            child: AnimatedContainer(
              duration: fc.motion.duration(FcMove.fade),
              padding: const EdgeInsets.all(FcSpace.x1),
              decoration: ShapeDecoration(
                shape: CircleBorder(
                  side: BorderSide(
                    width: 2.5,
                    color: isChosen
                        ? fc.colors.hue(hue).solid
                        : fc.colors.line.withValues(alpha: 0),
                  ),
                ),
              ),
              child: AgentOrb(hue: hue, size: _orb),
            ),
          ),
        ),
      ),
    );
  }
}
