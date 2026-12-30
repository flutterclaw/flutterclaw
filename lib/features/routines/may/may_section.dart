import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState;
import 'package:flutter/widgets.dart';

import '../../../app/look/tool_names.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'may_tool.dart';

/// The part of the form that says what a routine of this phone may do while
/// nobody is there to ask. What it needs and was refused lately comes first.
class MaySection extends ConsumerStatefulWidget {
  const MaySection({
    required this.agentId,
    required this.agentName,
    required this.may,
    required this.onChanged,
    required this.refused,
    this.needed = const {},
    super.key,
  });

  final String agentId;
  final String agentName;

  /// The names of the tools that are allowed.
  final Set<String> may;
  final void Function(String tool, {required bool may}) onChanged;

  /// The tools that were refused in the last runs.
  final Future<Set<String>> Function() refused;

  /// The tools that the example the user began with cannot do without.
  final Set<String> needed;

  @override
  ConsumerState<MaySection> createState() => _MaySectionState();
}

class _MaySectionState extends ConsumerState<MaySection> {
  /// What was allowed when the section opened stays on top when it is switched
  /// off, so that no row jumps away under the finger.
  late final Set<String> _first = widget.may;
  bool _showsAll = false;

  Future<({AgentTools tools, Set<String> refused})> _load() async {
    // Both at once. The second one never fails.
    final refused = widget.refused();
    final tools = await ref
        .read(thisPhoneProvider)
        .agents
        .tools(widget.agentId);
    return (tools: tools, refused: await refused);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(thisPhoneProvider).settings.all.watch(context);
    return Loaded(
      load: _load,
      // The rules for all agents are among the settings.
      about: (widget.agentId, settings.hash),
      waiting: const FcSkeleton.rows(2),
      builder: (context, found, _) =>
          _rows(context, found.tools, found.refused),
    );
  }

  Widget _rows(BuildContext context, AgentTools all, Set<String> refused) {
    final words = context.words;
    final tools = MayTool.among(
      all,
      wanted: {...refused, ...widget.needed},
      allowed: {..._first, ...widget.may},
    );
    final names = {for (final tool in tools) tool.name};
    final abilities = ref.watch(phoneProvider).abilities;
    // Allowed once, and no longer among the tools: it can still be taken back.
    final gone = [
      for (final name in {..._first, ...widget.may})
        if (!names.contains(name) &&
            appIn(name) == null &&
            siteIn(name) == null &&
            MayTool.isPossible(name, abilities))
          MayTool.former(name, all),
    ];
    bool isAllowed(MayTool tool) =>
        tool.isAllowedForAll || _first.contains(tool.name);
    bool isUrgent(MayTool tool) =>
        (refused.contains(tool.name) || widget.needed.contains(tool.name)) &&
        !tool.isOverruled &&
        !isAllowed(tool);
    final urgent = tools.where(isUrgent);
    final allowed = [...tools.where(isAllowed), ...gone];
    final rest = [
      for (final tool in tools)
        if (!isUrgent(tool) && !tool.isOverruled && !isAllowed(tool)) tool,
    ];
    final isBare = urgent.isEmpty && allowed.isEmpty;
    final sends = [...tools, ...gone].any((tool) => tool.sends && _may(tool));
    return FcSection(
      header: words.routinesMay,
      footer: [
        words.routinesMayFooter(widget.agentName),
        if (sends) words.routinesMaySends,
      ].join('\n'),
      children: [
        for (final tool in urgent)
          _row(
            context,
            tool,
            note: refused.contains(tool.name)
                ? words.routinesMayWasRefused
                : words.routinesMayNeeded,
          ),
        for (final tool in allowed) _row(context, tool),
        if (_showsAll)
          for (final tool in rest) _row(context, tool)
        else if (rest.isNotEmpty)
          FcRow(
            title: isBare ? words.routinesRefusedAllow : words.routinesMayMore,
            value: isBare ? words.routinesMayNone : null,
            trailing: const FcRowArrow.fold(isOpen: false),
            disclosure: false,
            onTap: () => setState(() => _showsAll = true),
          ),
        if (allowed.isEmpty && urgent.isEmpty && rest.isEmpty)
          FcRow(title: words.routinesMayNothing),
      ],
    );
  }

  bool _may(MayTool tool) =>
      tool.isAllowedForAll || widget.may.contains(tool.name);

  /// The system asks for its permission only while somebody looks at the app, and
  /// nobody does when a routine runs. So it asks now.
  Future<void> _allow(MayTool tool) async {
    if (tool.ability case final ability?) {
      final phone = ref.read(phoneProvider);
      if (phone.permission(ability) == PermissionState.notAsked) {
        if (!await attempt(context, () => phone.request(ability))) return;
        if (!mounted) return;
        // Says why the switch has stayed off.
        setState(() {});
        switch (phone.permission(ability)) {
          case PermissionState.notAsked || PermissionState.denied:
            return;
          case PermissionState.limited || PermissionState.granted:
        }
      }
    }
    widget.onChanged(tool.name, may: true);
  }

  Widget _row(BuildContext context, MayTool tool, {String? note}) {
    final words = context.words;
    final isRefused = switch (tool.ability) {
      final ability? =>
        ref.watch(phoneProvider).permission(ability) == PermissionState.denied,
      null => false,
    };
    return FcSwitchRow(
      key: ValueKey(tool.name),
      icon: tool.icon,
      title: words.nameOfToolInRoutine(tool.name),
      subtitle: [
        ?note,
        words.mayConsequence(tool),
        ?words.mayObstacle(tool, widget.agentName, isRefused: isRefused),
      ].join('\n'),
      value: _may(tool),
      onChanged: tool.isAllowedForAll
          ? null
          : (may) => may
                ? unawaited(_allow(tool))
                : widget.onChanged(tool.name, may: false),
    );
  }
}
