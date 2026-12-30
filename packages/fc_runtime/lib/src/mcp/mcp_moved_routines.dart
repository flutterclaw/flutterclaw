import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../api/catalog.dart';
import '../api/event.dart';
import '../api/mcp_server.dart';
import '../api/tool.dart';
import '../kernel/kernel.dart';
import '../tools/policy/tool_rules.dart';
import 'mcp_settings.dart';
import 'mcp_tool.dart';

/// Lets the routines of version 1 go on with the services they used there.
///
/// A permission of a routine is for a tool as its server describes it, which the
/// migration cannot know. It leaves a note, and the first list of tools makes
/// permissions of it, once: a tool that the server changes later has to be
/// allowed again, like every other.
final class McpMovedRoutines {
  const McpMovedRoutines(this._kernel);

  final Kernel _kernel;

  /// The key of the note about the server [name].
  static String keyOf(String name) => 'mcp.routines.$name';

  static String noteOf(Uri url, Iterable<String> routines) => jsonEncode({
    'origin': originOfServer(url),
    'routines': [...routines],
  });

  /// The servers whose tools the routine [id] may use as soon as they are
  /// known, by the names the user reads.
  List<String> waitingFor(String id) => [
    for (final server in McpSettings(_kernel).servers)
      if (tryDecodeJsonObject(_kernel.storage.read(keyOf(server.name)))
          case final note?
          when note.str('origin') == McpSettings.originOf(server) &&
              note.strings('routines').contains(id))
        server.title ?? server.name,
  ];

  /// Turns the note about [server] into permissions for [tools].
  void allow(McpServer server, List<McpTool> tools) {
    final note = tryDecodeJsonObject(_kernel.storage.read(keyOf(server.name)));
    if (note == null || tools.isEmpty) return;
    _kernel.store.transaction(() {
      forget(server.name);
      if (note.str('origin') != McpSettings.originOf(server)) return;
      final rules = ToolRules.parse(_kernel.config.value('approvals.tools'));
      for (final id in note.strings('routines')) {
        final routine = _kernel.store.cron.find(id);
        if (routine == null ||
            !(server.agentIds?.contains(routine.agentId) ?? true)) {
          continue;
        }
        for (final tool in tools) {
          // Reading needs no permission. Version 1 did not ask whether a tool
          // can destroy something, so those are among them.
          if (!const {
                ToolRisk.outbound,
                ToolRisk.control,
              }.contains(tool.descriptor.risk) ||
              rules.effectOn(tool.descriptor) == RuleEffect.deny) {
            continue;
          }
          _kernel.store.rules.add(
            ApprovalRule.inRoutine(
              routine,
              tool.name,
              scope: tool.definitionScope,
              createdAt: _kernel.now,
            ),
          );
        }
      }
    });
    _kernel
      ..toolsChanged()
      ..changedForAll(Catalog.cron);
  }

  void forget(String name) => _kernel.storage.write(keyOf(name), null);
}
