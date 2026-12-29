import 'package:fc_client/fc_client.dart' show MachineKind, Routine;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart'
    show PhoneApp, ScreenPermission, withPages;
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../agents/parts/rule_row.dart';

/// The apps agents use without another question, and to whom they write there.
/// Each can be taken back.
class AllowedApps extends ConsumerStatefulWidget {
  const AllowedApps({super.key});

  @override
  ConsumerState<AllowedApps> createState() => _AllowedAppsState();
}

class _AllowedAppsState extends ConsumerState<AllowedApps> with Acting {
  /// The names of the apps. Until they are known, and for one that is gone, the
  /// system's own name of it is shown.
  Map<String, String> _names = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<PhoneApp> apps;
    try {
      apps = await ref.read(phoneProvider).apps.list();
    } on Exception {
      return;
    }
    if (!mounted) return;
    setState(() => _names = {for (final it in withPages(apps)) it.id: it.name});
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final agents = ref.watch(thisPhoneProvider).agents;
    final names = {
      for (final agent in agents.all.watch(context)) agent.id: agent.name,
    };
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    final routines = {
      for (final routine
          in machine?.routines?.all.watch(context) ?? const <Routine>[])
        routine.id: routine.name,
    };
    final rows = [
      for (final rule in agents.rules.watch(context))
        if (ScreenPermission.of(rule.toolName, rule.scope) case final it?)
          _row(words, agents, rule, it, names[rule.agentId], routines),
    ];
    return FcSection(
      header: words.appsAllowed,
      footer: rows.isEmpty ? null : words.appsAllowedMore,
      children: rows.isEmpty
          ? [
              FcRow(
                title: words.appsAllowedNone,
                subtitle: words.appsAllowedNoneMore,
              ),
            ]
          : rows,
    );
  }

  Widget _row(
    Words words,
    PhoneAgents agents,
    ApprovalRule rule,
    ScreenPermission permission,
    String? agent,
    Map<String, String> routines,
  ) {
    final app = _names[permission.appId] ?? permission.appId;
    final who = agent ?? words.appThisPhone;
    return RuleRow(
      key: ValueKey(rule.id),
      title: switch (permission) {
        ScreenPermission(:final person?) => words.appsWrite(person, app),
        ScreenPermission(isToSend: true) => words.appsWriteAnybody(app),
        _ => app,
      },
      subtitle: switch (rule.routineId) {
        null => words.appsAllowedFor(who),
        final id => words.appsAllowedIn(who, routines[id] ?? ''),
      },
      button: words.appsRemove,
      isBusy: isBusy(rule.id),
      onPressed: () => act(() => agents.removeRule(rule.id), key: rule.id),
    );
  }
}
