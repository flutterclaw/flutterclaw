import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show ScreenPermission;
import 'package:flutter/widgets.dart';

import '../../../app/look/tool_names.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart' show AgentTools, ToolView, Trouble;
import '../../../words/words.dart';
import '../support.dart';
import 'may_tool.dart';

/// That the last run had to do without something, with the way to allow it.
/// Gone as soon as it is allowed, or the user has decided about it for all agents.
class RefusedBanner extends ConsumerWidget {
  const RefusedBanner({
    required this.machine,
    required this.routine,
    required this.refused,
    required this.onEdit,
    super.key,
  });

  final Machine machine;
  final Routine routine;
  final Set<String> refused;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (machine.kind != MachineKind.phone) return const SizedBox.shrink();
    final phone = ref.watch(thisPhoneProvider);
    final rules = phone.agents.rules.watch(context);
    final settings = phone.settings.all.watch(context);
    final missing = refused.difference(allowedIn(routine, rules));
    if (missing.isEmpty) return const SizedBox.shrink();
    return Loaded<AgentTools?>(
      load: () async {
        try {
          return await phone.agents.tools(routine.agentId);
        } on Trouble {
          // What was refused is still true. Only the way to change it is not known.
          return null;
        }
      },
      about: (routine.agentId, settings.hash),
      waiting: const SizedBox.shrink(),
      builder: (context, tools, _) => _banner(context, missing, tools),
    );
  }

  Widget _banner(BuildContext context, Set<String> refused, AgentTools? tools) {
    final decided = {
      for (final tool in tools?.tools ?? const <ToolView>[])
        if (tool.rule != null) tool.descriptor.name,
    };
    final missing = refused.difference(decided);
    if (missing.isEmpty) return const SizedBox.shrink();
    final canChoose =
        tools != null &&
        (missing.contains(ScreenPermission.tool) ||
            MayTool.among(
              tools,
              wanted: missing,
            ).any((tool) => missing.contains(tool.name)));
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    final canEdit = canChoose && changesRoutines(machine) && routine.canEdit;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(margin, FcSpace.x4, margin, 0),
      child: FcBanner(
        tone: FcTone.needsYou,
        text: words.routinesRefusedText(
          words.row([
            for (final tool in missing) words.nameOfToolInRoutine(tool),
          ]),
        ),
        action: canEdit ? words.routinesRefusedAllow : null,
        onAction: canEdit ? onEdit : null,
      ),
    );
  }
}

/// That the last run did not open addresses the agent had put together itself,
/// because nobody was there to look at them. They open once the user writes them
/// into the instruction.
class RefusedSites extends StatelessWidget {
  const RefusedSites({required this.sites, this.onEdit, super.key});

  final Set<String> sites;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(margin, FcSpace.x4, margin, 0),
      child: FcBanner(
        tone: FcTone.needsYou,
        text: words.routinesRefusedSites(
          words.list([for (final site in sites) words.revealed(site)]),
        ),
        action: onEdit == null ? null : words.routinesEditTitle,
        onAction: onEdit,
      ),
    );
  }
}
