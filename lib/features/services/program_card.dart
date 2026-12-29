import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';

/// Says in words what a program is, where it comes from and what it may do. The
/// user sees it before anything of it runs.
class ProgramCard extends StatelessWidget {
  const ProgramCard({required this.program, this.agentName, super.key});

  final McpProgram program;

  /// The agent whose files it may use.
  final String? agentName;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final kind = McpProgramKind.of(program);
    final agent = agentName;
    return FcSection(
      header: words.servicesRun,
      children: [
        FcRow(
          icon: FcIcon.terminal,
          title: words.servicesRunHere,
          // Somebody else wrote it: whole, with everything hidden in it.
          subtitle: words.revealed(program.line),
        ),
        if (kind case McpProgramKind(:final registry?, :final package?))
          FcRow(
            icon: FcIcon.download,
            title: words.servicesRunFrom(registry.label),
            subtitle: words.servicesRunFromText(words.revealed(package)),
          ),
        if (kind.needs.isNotEmpty)
          FcRow(
            icon: FcIcon.tool,
            title: words.servicesRunNeeds(kind.needs.join(', ')),
            subtitle: words.servicesRunNeedsText,
          ),
        FcRow(
          icon: FcIcon.approval,
          title: agent == null
              ? words.servicesRunCan
              : words.servicesRunFiles(agent),
          subtitle: agent == null
              ? words.servicesRunCannot
              : words.servicesFilesText(ShellExecutor.workspacePath),
        ),
      ],
    );
  }
}
