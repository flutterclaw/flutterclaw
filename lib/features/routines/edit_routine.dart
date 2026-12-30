import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PhoneApp;
import 'package:flutter/services.dart' show TextCapitalization;
import 'package:flutter/widgets.dart';

import '../../app/agent_look.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart' show PlaceAccess;
import '../../words/words.dart';
import 'clock_place.dart';
import 'edit_more.dart';
import 'form.dart';
import 'may/choose_app.dart';
import 'may/may_apps.dart';
import 'may/may_section.dart';
import 'may/may_sites.dart';
import 'may/may_tool.dart';
import 'result/run_report.dart';
import 'schedule/draft.dart';
import 'schedule/trigger_draft.dart' show possiblyBefore;
import 'seed.dart';
import 'support.dart';
import 'when/when_section.dart';

/// Creates a routine, or changes the one with [routineId].
class EditRoutine extends ConsumerStatefulWidget {
  const EditRoutine({this.machineId, this.routineId, super.key});

  final String? machineId;
  final String? routineId;

  @override
  ConsumerState<EditRoutine> createState() => _EditRoutineState();
}

class _EditRoutineState extends ConsumerState<EditRoutine> with Acting {
  final _prompt = TextEditingController();
  final _name = TextEditingController();

  /// Null until the routine or an agent for a new one is there.
  RoutineForm? _form;
  late RoutineForm _asOpened;
  bool _triedToSave = false;

  /// What the example needs that the user has chosen.
  Set<String> _needed = const {};

  bool get _isNew => widget.routineId == null;

  @override
  void dispose() {
    _prompt.dispose();
    _name.dispose();
    super.dispose();
  }

  Machine? _machine(String? id) => ref
      .read(fleetProvider)
      .machines
      .value
      .where((machine) => machine.id == id)
      .firstOrNull;

  /// The form as the editor starts with it, once there is something to start
  /// from.
  RoutineForm? _open() {
    final now = ref.read(nowProvider)();
    if (!_isNew) {
      final machine = _machine(widget.machineId);
      if (machine == null || !runsRoutines(machine)) return null;
      final routine = machine.routines!.all
          .watch(context)
          .where((routine) => routine.id == widget.routineId)
          .firstOrNull;
      return routine == null
          ? null
          : RoutineForm.of(routine, now, may: _allowed(machine, routine));
    }
    final agent = _firstAgent();
    if (agent == null) return null;
    final seed = ref.read(routineSeedProvider).take();
    _needed = seed?.needs ?? const {};
    return RoutineForm(
      machineId: agent.machineId,
      agentId: agent.id,
      name: seed?.name ?? '',
      prompt: seed?.prompt ?? '',
      schedule:
          (seed == null ? null : ScheduleDraft.of(seed.timing, now)) ??
          ScheduleDraft.initial(now),
    );
  }

  /// Only on this phone, routines do not ask anybody.
  Set<String> _allowed(Machine machine, Routine routine) =>
      machine.kind != MachineKind.phone
      ? const {}
      : allowedIn(routine, ref.read(thisPhoneProvider).agents.rules.value);

  /// Read once for both parts of the form that show it.
  Future<RefusedLately> _refused(Machine machine, Routine routine) =>
      _refusedLately ??= refusedLately(machine, routine);
  Future<RefusedLately>? _refusedLately;

  /// The agent of the machine the user came from, or the usual one.
  AgentSummary? _firstAgent() {
    final machines = [
      for (final machine in ref.read(fleetProvider).machines.watch(context))
        if (changesRoutines(machine)) machine,
    ];
    final wanted = machines.where((machine) => machine.id == widget.machineId);
    final usual = usualAgent(ref);
    if (wanted.isEmpty &&
        usual != null &&
        machines.any((machine) => machine.id == usual.machineId)) {
      return usual;
    }
    for (final machine in [...wanted, ...machines]) {
      final agents = machine.agents.all.watch(context);
      if (agents.isEmpty) continue;
      return agents.firstWhere(
        (agent) => agent.isDefault,
        orElse: () => agents.first,
      );
    }
    return null;
  }

  void _change(RoutineForm form) {
    final schedule = form.schedule;
    // A routine follows only those of its own agent.
    final isMoved = form.agentId != _form?.agentId && schedule != null;
    setState(
      () => _form = isMoved
          ? form.copyWith(
              schedule: schedule.copyWith(
                trigger: schedule.trigger.copyWith(before: () => null),
              ),
            )
          : form,
    );
  }

  bool get _isDirty => _form?.differsFrom(_asOpened) ?? false;

  Future<void> _askToDiscard() async {
    // What is being saved can no longer be discarded.
    if (isBusy()) return;
    final words = context.words;
    final navigator = AppNavigator.of(context);
    final discard = await showFcConfirm(
      context,
      title: words.routinesDiscardTitle,
      confirm: words.routinesDiscard,
      cancel: words.routinesKeepEditing,
      destructive: true,
    );
    if (discard && mounted) navigator.uncover();
  }

  Future<void> _save() async {
    final form = _form!;
    final machine = _machine(form.machineId);
    final now = ref.read(nowProvider)();
    final isValid =
        form.prompt.trim().isNotEmpty &&
        (!form.isRescheduled || form.schedule?.problem(now) == null);
    if (!isValid || machine?.routines == null) {
      setState(() => _triedToSave = true);
      FcHaptics.failed();
      return;
    }
    final words = context.words;
    final navigator = AppNavigator.of(context);
    final book = machine!.routines!;
    final host = ref.read(phoneProvider);
    final phone = ref.read(thisPhoneProvider);
    final places = phone.triggers.places;
    Routine? saved;
    final done = await act(
      () async {
        final original = form.original;
        if (form.schedule
            case ScheduleDraft(kind: RepeatKind.event, :final trigger)
            when trigger.kind.isPlace && machine.kind == MachineKind.phone) {
          // The page of the routine says what is missing after a refusal.
          if (places.access.value != PlaceAccess.granted) await places.ask();
        }
        final routine = saved = original == null
            ? await book.create(form.draft)
            : await book.save(original, form.draft);
        if (machine.kind == MachineKind.phone) {
          final named = form.may.any((name) => appIn(name) != null)
              ? await appsById(host)
              : const <String, PhoneApp>{};
          await allowOnly(
            phone.agents,
            routine.id,
            form.may,
            labelOf: (it) {
              final app = named[it.appId]?.name ?? it.appId;
              return switch (it.person) {
                null => words.routinesAppsUsing(app),
                final person => words.routinesAppsWriting(person, app),
              };
            },
          );
        }
      },
      say: (trouble) => saved == null
          ? words.trouble(trouble)
          : joinSentences([words.routinesMayNotSaved, words.trouble(trouble)]),
    );
    if (!mounted) return;
    final routine = saved;
    if (!done || routine == null) {
      // It exists now, so that trying again must not make a second one.
      if (routine != null) _change(_form!.savedAs(routine));
      return;
    }
    showFcNotice(context, switch (routine) {
      _ when !_isNew => words.routinesSaved,
      Routine(timing: RunByHand()) => words.routinesCreatedByHand(routine.name),
      _ => words.routinesCreated(routine.name),
    }, icon: FcIcon.check);
    if (_isNew) {
      navigator.go(Destination.routines, [RoutineSpot(machine.id, routine.id)]);
    } else {
      navigator.uncover();
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    if (_form == null) {
      final form = _open();
      if (form != null) {
        _form = _asOpened = form;
        _prompt.text = form.prompt;
        _name.text = form.name;
      }
    }
    final form = _form;
    final machine = form == null ? null : _machine(form.machineId);
    final isGone =
        form != null &&
        form.original != null &&
        !(machine?.routines?.all
                .watch(context)
                .any((routine) => routine.id == form.original!.id) ??
            false);
    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askToDiscard();
      },
      child: FcPage(
        title: _isNew ? words.routinesNew : words.routinesEditTitle,
        grouped: true,
        leading: FcBarItem(
          id: 'cancel',
          label: words.appCancel,
          icon: FcIcon.close,
          onPressed: () => Navigator.maybePop(context),
        ),
        items: [
          if (form != null)
            FcBarItem(
              id: 'save',
              label: _isNew ? words.routinesAdd : words.appSave,
              icon: FcIcon.check,
              // The title needs the room beside the symbols of iOS.
              showLabel: !context.fc.isApple,
              prominent: true,
              onPressed: isBusy() || isGone ? null : _save,
            ),
        ],
        slivers: [
          if (form == null || machine == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: FcEmpty(
                  icon: FcIcon.routines,
                  title: _isNew
                      ? words.routinesNoAgent
                      : words.routinesGoneTitle,
                ),
              ),
            )
          else
            SliverToBoxAdapter(child: _fields(context, form, machine, isGone)),
          const SliverSafeArea(
            top: false,
            sliver: SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
          ),
        ],
      ),
    );
  }

  Widget _fields(
    BuildContext context,
    RoutineForm form,
    Machine machine,
    bool isGone,
  ) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    final schedule = form.schedule;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isGone)
          Padding(
            padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, 0),
            child: FcBanner(tone: FcTone.danger, text: words.routinesRemoved),
          ),
        Padding(
          padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
          child: FcTextField(
            controller: _prompt,
            label: words.routinesPrompt,
            hint: words.routinesPromptHint,
            help: words.routinesPromptHelp,
            error: _triedToSave && form.prompt.trim().isEmpty
                ? words.routinesPromptMissing
                : null,
            lines: 5,
            maxLines: 14,
            autofocus: _isNew && form.prompt.isEmpty,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (value) => _change(form.copyWith(prompt: value)),
          ),
        ),
        if (schedule != null)
          ScheduleSection(
            draft: schedule,
            now: ref.watch(nowProvider)(),
            place: ClockPlace(
              machine,
              machine.routines!.all.watch(context),
              timeZone: schedule.timeZone,
              isAndroid: ref.watch(factsProvider).isAndroid,
            ),
            original: form.original,
            showsProblem: _triedToSave,
            others: possiblyBefore(
              machine.routines!.all.watch(context),
              agentId: form.agentId,
              routineId: form.original?.id,
            ),
            onChanged: (next) => _change(_form!.copyWith(schedule: next)),
          ),
        if (machine.kind == MachineKind.phone)
          MaySection(
            key: ValueKey(form.agentId),
            agentId: form.agentId!,
            agentName: agentOf(context, machine, form.agentId!).name,
            may: form.may,
            onChanged: (tool, {required may}) => _change(
              _form!.copyWith(
                may: may
                    ? _form!.may.union({tool})
                    : _form!.may.difference({tool}),
              ),
            ),
            needed: _needed,
            refused: () async => switch (form.original) {
              final routine? => (await _refused(machine, routine)).tools,
              null => const {},
            },
          ),
        if (machine.kind == MachineKind.phone)
          MaySites(
            key: ValueKey(('sites', form.agentId)),
            may: form.may,
            refused: () async => switch (form.original) {
              final routine? => (await _refused(machine, routine)).sites,
              null => const {},
            },
            onChanged: (may) => _change(_form!.copyWith(may: may)),
          ),
        if (machine.kind == MachineKind.phone &&
            ref.watch(factsProvider).canControlScreen)
          MayApps(
            key: ValueKey(('apps', form.agentId)),
            agentId: form.agentId!,
            may: form.may,
            onChanged: (may) => _change(_form!.copyWith(may: may)),
          ),
        MoreSection(
          form: form,
          machine: machine,
          name: _name,
          onChanged: _change,
        ),
      ],
    );
  }
}
