import 'package:fc_client/fc_client.dart' show Trouble;
import 'package:flutter/widgets.dart';

import '../../../local/this_phone.dart' show AgentTools, PhoneAgents;
import '../../../words/words.dart';
import '../form.dart';
import 'guessed_needs.dart';
import 'missing_needs.dart';
import 'needs_sheet.dart';

/// Asks once whether a routine may do what its task seems to need. Nobody can be
/// asked while it runs, and without the permission it would only fail.
final class NeedsQuestion {
  /// What the user did not want to allow. It is not asked again when saving has
  /// failed.
  final Set<String> _declined = {};

  /// The names of the tools the user allows for [form], also none. Null when the
  /// question was closed: then nothing was decided.
  Future<Set<String>?> ask(
    BuildContext context,
    PhoneAgents agents,
    RoutineForm form, {
    required String agentName,
    required Set<String> needs,
  }) async {
    final words = context.words;
    final AgentTools tools;
    try {
      tools = await agents.tools(form.agentId!);
    } on Trouble {
      // Nobody knows what could be allowed. The page of the routine tells what it
      // had to do without.
      return const {};
    }
    final missing = words.missingNeeds(
      tools,
      needs: needs,
      services: words
          .servicesIn(form.prompt, tools)
          .difference(words.servicesIn(form.original?.prompt ?? '', tools)),
      may: {...form.may, ..._declined},
    );
    if (missing.isEmpty) return const {};
    if (!context.mounted) return null;
    final allowed = await showNeedsSheet(
      context,
      missing,
      agentName: agentName,
      isNew: form.original == null,
    );
    if (allowed == null) return null;
    _declined.addAll({
      for (final need in missing)
        for (final tool in need.tools)
          if (!allowed.contains(tool.name)) tool.name,
    });
    return allowed;
  }
}
