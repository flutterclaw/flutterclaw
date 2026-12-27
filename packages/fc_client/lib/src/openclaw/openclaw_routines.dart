import 'dart:async';

import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../api/live.dart';
import '../api/routines.dart';
import '../api/trouble.dart';
import 'openclaw_catalog.dart';
import 'openclaw_core.dart';
import 'openclaw_listened.dart';
import 'openclaw_routine_mapping.dart';

final _log = Logger('client.openclaw.routines');

/// The cron jobs of a gateway.
final class OpenClawRoutines implements RoutineBook {
  OpenClawRoutines(this._core, this._agents) {
    _all = ListenedValue(
      const [],
      onListen: () {
        _unbind = _core.onGateway(_bind);
      },
      onCancel: () {
        _unbind?.call();
        _unbind = null;
        _bind(null);
      },
    );
  }

  final OpenClawCore _core;
  final OpenClawAgents _agents;
  late final ListenedValue<List<Routine>> _all;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  void Function()? _unbind;
  Timer? _timer;

  /// Jobs that only put a note into the main session, by id.
  final Set<String> _notes = {};
  final Map<String, CronJob> _jobs = {};

  @override
  Live<List<Routine>> get all => _all;

  void _bind(OpenClawOperator? gateway) {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _timer?.cancel();
    _timer = null;
    if (gateway == null || !_all.hasListener) return;
    _subscriptions.addAll([
      gateway.connection.statusChanges.listen((status) {
        if (status is ConnectionReady) unawaited(refresh());
      }),
      // Several events come for one change.
      gateway.cron.changes.listen((_) {
        _timer ??= _core.setup.timers(const Duration(milliseconds: 300), () {
          _timer = null;
          unawaited(refresh());
        });
      }),
    ]);
    if (_core.isReady) unawaited(refresh());
  }

  Routine _routine(CronJob job) {
    _jobs[job.id] = job;
    if (job.payload is CronSystemEvent) {
      _notes.add(job.id);
    } else {
      _notes.remove(job.id);
    }
    return routineOf(job, _core.id, _agents.main?.id ?? 'main');
  }

  @override
  Future<void> refresh() async {
    final gateway = _core.gateway;
    if (gateway == null || !_core.isReady) return;
    try {
      final jobs = await gateway.cron.list();
      if (_core.isClosed) return;
      _jobs.clear();
      _all.value = List.unmodifiable(jobs.map(_routine));
    } on OpenClawException catch (error) {
      _log.warning('Loading routines failed: ${error.runtimeType}');
    }
  }

  @override
  Future<Routine> create(RoutineDraft draft) async {
    final job = await _core.ask(
      (gateway) => gateway.cron.add(
        CronDraft(
          name: draft.name,
          agentId: draft.agentId,
          schedule: scheduleOf(draft.timing),
          payload: CronAgentTurn(draft.prompt, model: draft.model),
          delivery: deliveryOf(draft.deliverTo),
          isEnabled: draft.isEnabled,
        ),
      ),
    );
    final routine = _routine(job);
    await refresh();
    return routine;
  }

  @override
  Future<Routine> save(Routine routine, RoutineDraft draft) async {
    if (!routine.canEdit) {
      throw const Trouble(TroubleKind.unsupported);
    }
    final patch = patchOf(routine, draft, isNote: _notes.contains(routine.id));
    if (patch.isEmpty) return routine;
    await _core.ask(
      (gateway) => gateway.connection.request(
        'cron.update',
        params: {'id': routine.id, 'patch': patch},
      ),
    );
    await refresh();
    final job = _jobs[routine.id];
    if (job == null) throw const Trouble(TroubleKind.notFound);
    return _routine(job);
  }

  @override
  Future<void> setEnabled(Routine routine, {required bool enabled}) async {
    await _core.ask(
      (gateway) => gateway.cron.setEnabled(routine.id, enabled: enabled),
    );
    await refresh();
  }

  @override
  Future<void> delete(Routine routine) async {
    await _core.ask((gateway) => gateway.cron.remove(routine.id));
    await refresh();
  }

  @override
  Future<void> run(Routine routine) async {
    final started = await _core.ask((gateway) => gateway.cron.run(routine.id));
    if (started == null) throw const Trouble(TroubleKind.busy);
  }

  @override
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20}) async {
    final runs = await _core.ask(
      (gateway) => gateway.cron.runs(routine.id, limit: limit),
    );
    return [for (final run in runs) runOf(run, routine)];
  }

  void close() {
    _unbind?.call();
    _unbind = null;
    _bind(null);
    _all.close();
  }
}
