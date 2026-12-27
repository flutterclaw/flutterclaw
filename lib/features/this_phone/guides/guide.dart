import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../local/this_phone.dart' show GatewayPort;
import '../../../words/words.dart';
import 'agent_guide.dart';
import 'guide_frame.dart';
import 'hermes_guide.dart';
import 'openclaw_guide.dart';
import 'program_guide.dart';
import 'terminal_guide.dart';

/// What can be connected to this phone, each with its own short way.
enum Guide {
  desktop(FcIcon.computer),
  browser(FcIcon.web),
  terminal(FcIcon.terminal),
  openClaw(FcIcon.phone, GatewayPort.openClaw),
  agent(FcIcon.agents),
  program(FcIcon.key);

  const Guide(this.icon, [this.port = GatewayPort.hermes]);

  final FcIcon icon;

  /// Where the guide leads to.
  final GatewayPort port;

  String titleIn(Words words) => switch (this) {
    desktop => words.phoneDesktop,
    browser => words.phoneBrowser,
    terminal => words.phoneTerminal,
    openClaw => words.phoneOpenClaw,
    agent => words.phoneAgent,
    program => words.phoneProgram,
  };

  String aboutIn(Words words) => switch (this) {
    desktop => words.phoneDesktopWhat,
    browser => words.phoneBrowserWhat,
    terminal => words.phoneTerminalWhat,
    openClaw => words.phoneOpenClawWhat,
    agent => words.phoneAgentWhat,
    program => words.phoneProgramWhat,
  };
}

Future<void> showGuide(BuildContext context, Guide guide) => showFcSheet(
  context,
  title: guide.titleIn(context.words),
  initial: 0.75,
  builder: (context) => GuideFrame(
    port: guide.port,
    child: switch (guide) {
      Guide.desktop => const HermesGuide(isBrowser: false),
      Guide.browser => const HermesGuide(isBrowser: true),
      Guide.terminal => const TerminalGuide(),
      Guide.openClaw => const OpenClawGuide(),
      Guide.agent => const AgentGuide(),
      Guide.program => const ProgramGuide(),
    },
  ),
);
