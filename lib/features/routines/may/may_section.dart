import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/tool_names.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import 'may_tool.dart';

/// The part of the form that says what a routine of this phone may do while
/// nobody is there to ask. What was refused lately comes first.
class MaySection extends ConsumerStatefulWidget {
  const MaySection({
    required this.agentId,
    required this.agentName,
    required this.may,
    required this.onChanged,
    required this.refused,
    super.key,
  });

  final String agentId;
  final String agentName;

  /// The names of the tools that are allowed.
  final Set<String> may;
  final void Function(String tool, {required bool may}) onChanged;

  /// The tools that were refused in the last runs.
  final Future<Set<String>> Function() refused;

  @override
  ConsumerState<MaySection> createState() => _MaySectionState();
}

class _MaySectionState extends ConsumerState<MaySection> {
  /// What was allowed when the section opened stays on top when it is switched
  /// off, so that no row jumps away under the finger.
  late final Set<String> _first = widget.may;
  bool _showsAll = false;

  Future<({List<MayTool> tools, Set<String> refused})> _load() async {
    // Both at once. The second one never fails.
    final refused = widget.refused();
    final tools = await ref
        .read(thisPhoneProvider)
        .agents
        .tools(widget.agentId);
    return (tools: MayTool.among(tools), refused: await refused);
  }

  @override
  Widget build(BuildContext context) => Loaded(
    load: _load,
    about: widget.agentId,
    waiting: const FcSkeleton.rows(2),
    builder: (context, found, _) => _rows(context, found.tools, found.refused),
  );

  Widget _rows(BuildContext context, List<MayTool> tools, Set<String> refused) {
    final words = context.words;
    final names = {for (final tool in tools) tool.name};
    // Allowed once, and no longer among the tools: it can still be taken back.
    final gone = [
      for (final name in {..._first, ...widget.may})
        if (!names.contains(name)) MayTool(name, works: false),
    ];
    bool isUrgent(MayTool tool) =>
        refused.contains(tool.name) &&
        !tool.isOverruled &&
        !_first.contains(tool.name);
    final urgent = tools.where(isUrgent);
    final allowed = [
      ...tools.where((tool) => _first.contains(tool.name)),
      ...gone,
    ];
    final rest = [
      for (final tool in tools)
        if (!isUrgent(tool) && !tool.isOverruled && !_first.contains(tool.name))
          tool,
    ];
    final isBare = urgent.isEmpty && allowed.isEmpty;
    final sends = [
      ...tools,
      ...gone,
    ].any((tool) => tool.sends && widget.may.contains(tool.name));
    return FcSection(
      header: words.routinesMay,
      footer: [
        words.routinesMayFooter(widget.agentName),
        if (sends) words.routinesMaySends,
      ].join('\n'),
      children: [
        for (final tool in urgent)
          _row(context, tool, note: words.routinesMayWasRefused),
        for (final tool in allowed) _row(context, tool),
        if (_showsAll)
          for (final tool in rest) _row(context, tool)
        else if (rest.isNotEmpty)
          FcRow(
            title: isBare ? words.routinesRefusedAllow : words.routinesMayMore,
            value: isBare ? words.routinesMayNone : null,
            trailing: FcIconView(
              FcIcon.down,
              color: context.colors.textSecondary,
              label: context.strings.expand,
            ),
            disclosure: false,
            onTap: () => setState(() => _showsAll = true),
          ),
        if (allowed.isEmpty && urgent.isEmpty && rest.isEmpty)
          FcRow(title: words.routinesMayNothing),
      ],
    );
  }

  Widget _row(BuildContext context, MayTool tool, {String? note}) {
    final words = context.words;
    return FcSwitchRow(
      key: ValueKey(tool.name),
      icon: tool.icon,
      title: words.nameOfToolInRoutine(tool.name),
      subtitle: [
        ?note,
        words.mayConsequence(tool),
        ?words.mayObstacle(tool, widget.agentName),
      ].join('\n'),
      value: widget.may.contains(tool.name),
      onChanged: (may) => widget.onChanged(tool.name, may: may),
    );
  }
}
