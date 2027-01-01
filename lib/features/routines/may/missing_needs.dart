import 'package:fc_design/fc_design.dart' show FcIcon;

import '../../../app/look/tool_names.dart';
import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart' show AgentTools;
import '../../../words/words.dart';
import 'may_tool.dart';

/// Something a task needs and may not use yet.
final class MissingNeed {
  const MissingNeed({
    required this.title,
    required this.icon,
    required this.about,
    required this.tools,
  });

  final String title;
  final FcIcon icon;

  /// What happens when it is allowed.
  final String about;

  /// One of the phone, or all with which a service is read.
  final List<MayTool> tools;

  /// Why allowing it is not enough: there is no account or messenger yet.
  MayLack? get lack => switch (tools) {
    [MayTool(:final lack)] when lack != MayLack.access => lack,
    _ => null,
  };
}

extension MissingNeeds on Words {
  /// What of [needs] and of the [services] is neither among what the routine
  /// [may] do nor allowed or forbidden for all agents.
  List<MissingNeed> missingNeeds(
    AgentTools all, {
    required Set<String> needs,
    required Set<String> services,
    required Set<String> may,
  }) {
    final offered = [
      for (final tool in MayTool.among(all, wanted: needs))
        if (!tool.isAllowedForAll &&
            !tool.isOverruled &&
            !may.contains(tool.name))
          tool,
    ];
    final setOf = {
      for (final tool in all.tools)
        tool.descriptor.name: tool.descriptor.toolset,
    };
    return [
      for (final tool in offered)
        if (needs.contains(tool.name))
          MissingNeed(
            title: nameOfToolInRoutine(tool.name),
            icon: tool.icon,
            about: mayConsequence(tool),
            tools: [tool],
          ),
      for (final service in services)
        // What it may change there is chosen one by one, with its consequence.
        if ([
              for (final tool in offered)
                if (setOf[tool.name] == service &&
                    !tool.sends &&
                    tool.lack == null)
                  tool,
            ]
            case final readers when readers.isNotEmpty)
          MissingNeed(
            title: toolset(service),
            icon: iconOfToolset(service),
            about: routinesNeedsService,
            tools: readers,
          ),
    ];
  }
}
