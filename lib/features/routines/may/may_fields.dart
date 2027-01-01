import 'package:fc_client/fc_client.dart';
import 'package:flutter/widgets.dart';

import '../../../app/agent_look.dart';
import '../../../app/services/app_services.dart';
import '../form.dart';
import '../result/run_report.dart';
import 'may_apps.dart';
import 'may_section.dart';
import 'may_sites.dart';

/// What a routine of this phone may do without asking: with its tools, on
/// websites and in other apps.
class MayFields extends ConsumerStatefulWidget {
  const MayFields({
    required this.form,
    required this.machine,
    required this.needed,
    required this.guessed,
    required this.onChanged,
    super.key,
  });

  final RoutineForm form;
  final Machine machine;

  /// See [MaySection.needed].
  final Set<String> needed;

  /// See [MaySection.guessed].
  final Set<String> guessed;
  final ValueChanged<Set<String>> onChanged;

  @override
  ConsumerState<MayFields> createState() => _MayFieldsState();
}

class _MayFieldsState extends ConsumerState<MayFields> {
  /// Read once for both parts that show it.
  Future<RefusedLately>? _refusedLately;

  Future<RefusedLately?> _refused() async => switch (widget.form.original) {
    final routine? => _refusedLately ??= refusedLately(widget.machine, routine),
    null => null,
  };

  @override
  Widget build(BuildContext context) {
    final form = widget.form;
    final agentId = form.agentId!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MaySection(
          key: ValueKey(agentId),
          agentId: agentId,
          agentName: agentOf(context, widget.machine, agentId).name,
          may: form.may,
          // Asking the system takes a while, and something else may have been
          // changed since.
          onChanged: (tool, {required may}) => widget.onChanged(
            may
                ? widget.form.may.union({tool})
                : widget.form.may.difference({tool}),
          ),
          needed: widget.needed,
          guessed: widget.guessed,
          refused: () async => (await _refused())?.tools ?? const {},
        ),
        MaySites(
          key: ValueKey(('sites', agentId)),
          may: form.may,
          refused: () async => (await _refused())?.sites ?? const {},
          onChanged: widget.onChanged,
        ),
        if (ref.watch(factsProvider).canControlScreen)
          MayApps(
            key: ValueKey(('apps', agentId)),
            agentId: agentId,
            may: form.may,
            onChanged: widget.onChanged,
          ),
      ],
    );
  }
}
