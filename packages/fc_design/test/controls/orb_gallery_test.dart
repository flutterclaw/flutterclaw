import 'package:fc_design/testing.dart';
import 'package:flutter/widgets.dart';

import 'support.dart';

/// Pictures of the orb: build/shots/controls/orb_*.png.
void main() {
  shootGallery('orb', () => const _Orbs());
  shootGallery('orb_large', () => const _Large());
  shootGallery(
    'orb_alive',
    () => const _Alive(),
    looks: const [
      FcLook(DesignLanguage.cupertino, reduceMotion: false),
      FcLook(
        DesignLanguage.cupertino,
        brightness: Brightness.dark,
        reduceMotion: false,
      ),
    ],
    before: (tester) async {
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 42));
      }
    },
  );
}

class _Orbs extends StatelessWidget {
  const _Orbs();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      spacing: 14,
      children: [
        for (final hue in AgentHue.values)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              AgentOrb(hue: hue, size: 20),
              AgentOrb(hue: hue),
              AgentOrb(hue: hue, state: OrbState.needsYou),
              AgentOrb(hue: hue, state: OrbState.failed),
              AgentOrb(hue: hue, state: OrbState.off),
              AgentOrb(hue: hue, emoji: '🦞'),
              AgentOrb(hue: hue, size: 56),
            ],
          ),
      ],
    ),
  );
}

class _Large extends StatelessWidget {
  const _Large();

  @override
  Widget build(BuildContext context) => const Center(
    child: Column(
      spacing: 24,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        AgentOrb(hue: AgentHue.wing, size: 220),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 16,
          children: [
            AgentOrb(hue: AgentHue.coral, size: 96),
            AgentOrb(hue: AgentHue.lagoon, size: 96, state: OrbState.needsYou),
            AgentOrb(hue: AgentHue.lime, size: 96, state: OrbState.failed),
          ],
        ),
        AgentOrb(hue: AgentHue.orchid, size: 96, state: OrbState.working),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 16,
          children: [
            AgentOrb(hue: AgentHue.coral, size: 96, state: OrbState.off),
            AgentOrb(hue: AgentHue.graphite, size: 96),
            AgentOrb(hue: AgentHue.tangerine, size: 96, emoji: '🐙'),
          ],
        ),
      ],
    ),
  );
}

class _Alive extends StatefulWidget {
  const _Alive();

  @override
  State<_Alive> createState() => _AliveState();
}

class _AliveState extends State<_Alive> {
  final _loud = ValueNotifier<double>(0.9);

  @override
  void dispose() {
    _loud.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
    children: [
      const Center(
        child: AgentOrb(hue: AgentHue.wing, size: 220, state: OrbState.working),
      ),
      Center(
        child: AgentOrb(
          hue: AgentHue.lagoon,
          size: 220,
          state: OrbState.listening,
          level: _loud,
        ),
      ),
      const Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          AgentOrb(hue: AgentHue.coral, size: 20, state: OrbState.working),
          AgentOrb(hue: AgentHue.coral, state: OrbState.working),
          AgentOrb(hue: AgentHue.coral, size: 96, state: OrbState.working),
        ],
      ),
    ],
  );
}
