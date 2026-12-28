import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/live.dart';
import '../../api/routines.dart';
import '../../api/trouble.dart';
import '../../listened_value.dart';
import '../../routines/routine_shelf.dart';
import '../line.dart';
import 'routine_codec.dart';

/// The cron jobs of a Hermes server.
///
/// They are read and changed over REST, which carries the whole job. Servers
/// without it are asked over the socket, which knows less: such jobs can be
/// listed, paused and removed.
final class HermesRoutineBook implements RoutineBook {
  HermesRoutineBook({
    required this._line,
    required this._machineId,
    required this._profiles,
  }) {
    _all = ListenedValue(const [], onListen: _listened);
  }

  static final Logger _log = Logger('fc.client.hermes.routines');

  final HermesLine _line;
  final String _machineId;
  final List<String> Function() _profiles;
  late final ListenedValue<List<Routine>> _all;

  /// The most a server gives at once.
  static const int _inboxLimit = 200;
  late final RoutineShelf _shelf = RoutineShelf(
    show: (routines) => _all.value = routines,
    delete: delete,
  );
  Future<void>? _reading;
  bool _readAgain = false;
  bool _isStale = true;

  @override
  Live<List<Routine>> get all => _all;

  void _listened() {
    if (_isStale) unawaited(_quietly());
  }

  /// The jobs changed on the server, or the connection came up again.
  void changed() {
    _isStale = true;
    if (_all.hasListener) unawaited(_quietly());
  }

  Future<void> _quietly() => refresh().catchError((Object error) {
    _log.info('Could not read the routines: ${error.runtimeType}');
  });

  @override
  Future<void> refresh() {
    if (_reading case final running?) {
      // The change may be newer than what that one reads.
      _readAgain = true;
      return running;
    }
    return _reading = _line.attempt(_readAll).whenComplete(() {
      _reading = null;
    });
  }

  Future<void> _readAll() async {
    do {
      _readAgain = false;
      _isStale = false;
      try {
        _shelf.all = await _jobs();
      } on Object {
        _isStale = true;
        rethrow;
      }
    } while (_readAgain);
  }

  Future<List<Routine>> _jobs() async {
    Future<List<Routine>> of(List<HermesCronJob> jobs, String agentId) async {
      final unread = await _unreadOf(jobs, agentId);
      return [
        for (final job in jobs)
          routineOf(
            job,
            machineId: _machineId,
            agentId: agentId,
            unread: unread,
          ),
      ];
    }

    try {
      return await of(await _line.api.jobs.list(), _profiles().first);
    } on HermesUnsupported {
      return [
        for (final profile in _profiles())
          ...await of(
            await _line.gateway.automations.jobs(profile: profile),
            profile,
          ),
      ];
    }
  }

  /// The jobs of Hermes do not say what is unread, its inbox does. The gateway of
  /// this app says it with every job.
  Future<UnreadResults> _unreadOf(
    List<HermesCronJob> jobs,
    String agentId,
  ) async {
    final asked = {
      for (final job in jobs)
        if (job.lastRunAt != null && !job.raw.containsKey('unread_count'))
          job.profile ?? agentId,
    };
    final counts = <String, int>{};
    for (final profile in asked) {
      for (final item in await _inbox(profile)) {
        if (!item.isUnread || item.isRunning) continue;
        counts[item.jobId] = (counts[item.jobId] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Nothing when the server has no inbox or does not show it to this app: the
  /// routines are worth showing without it.
  Future<List<HermesInboxItem>> _inbox(String profile) async {
    try {
      final inbox = await _line.gateway.automations.inbox(
        profile: profile,
        limit: _inboxLimit,
      );
      return inbox.items;
    } on Exception catch (error) {
      _log.info('Could not read the inbox: ${error.runtimeType}');
      return const [];
    }
  }

  @override
  Future<Routine> create(RoutineDraft draft) => _line.attempt(() async {
    final job = await _line.api.jobs.create(
      newJobFields(draft),
      profile: draft.agentId,
    );
    final created = routineOf(
      job,
      machineId: _machineId,
      agentId: draft.agentId,
    );
    _shelf.put(created);
    if (mustPause(job)) return _switch(created, isEnabled: false);
    return created;
  });

  @override
  Future<Routine> save(Routine routine, RoutineDraft draft) =>
      _line.attempt(() async {
        if (draft.agentId != routine.agentId) {
          throw const Trouble(
            TroubleKind.unsupported,
            detail: 'A routine cannot change its agent',
          );
        }
        final fields = changedFields(routine, draft);
        var saved = routine;
        if (fields.isNotEmpty) {
          final job = await _line.api.jobs.update(
            routine.id,
            fields,
            profile: routine.agentId,
          );
          saved = routineOf(
            job,
            machineId: _machineId,
            agentId: routine.agentId,
            unread: {routine.id: routine.unreadCount},
          );
          _shelf.put(saved);
          if (mustPause(job)) return _switch(saved, isEnabled: false);
        }
        if (draft.timing is RunByHand) return saved;
        // One that got a time is still paused on the server.
        final wasByHand = routine.timing is RunByHand;
        final was = wasByHand ? saved.isEnabled : routine.isEnabled;
        if (draft.isEnabled != was) {
          saved = await _switch(saved, isEnabled: draft.isEnabled);
        }
        return saved;
      });

  @override
  Future<void> setEnabled(Routine routine, {required bool enabled}) async {
    // One that only runs by hand may be stored as a paused one, and stays so.
    if (routine.timing is RunByHand) return;
    await _line.attempt(() => _switch(routine, isEnabled: enabled));
  }

  Future<Routine> _switch(Routine routine, {required bool isEnabled}) async {
    final job = await _withSocket(
      () => isEnabled
          ? _line.api.jobs.resume(routine.id, profile: routine.agentId)
          : _line.api.jobs.pause(routine.id, profile: routine.agentId),
      () => isEnabled
          ? _line.gateway.automations.resume(
              routine.id,
              profile: routine.agentId,
            )
          : _line.gateway.automations.pause(
              routine.id,
              profile: routine.agentId,
            ),
    );
    final next = routineOf(
      job,
      machineId: _machineId,
      agentId: routine.agentId,
      unread: {routine.id: routine.unreadCount},
    );
    _shelf.put(next);
    return next;
  }

  @override
  Future<void> delete(Routine routine) => _line.attempt(() async {
    try {
      await _withSocket(
        () => _line.api.jobs.delete(routine.id, profile: routine.agentId),
        () => _line.gateway.automations.remove(
          routine.id,
          profile: routine.agentId,
        ),
      );
    } on HermesApiError catch (error) {
      if (!error.isNotFound) rethrow;
    }
    _shelf.drop(routine);
  });

  @override
  RoutineRemoval remove(Routine routine) => _shelf.remove(routine);

  @override
  Future<void> run(Routine routine) => _line.attempt(() async {
    await _withSocket(
      () => _line.api.jobs.trigger(routine.id, profile: routine.agentId),
      () => _line.gateway.automations.runNow(routine.id, requestId: newUuid()),
    );
    changed();
  });

  @override
  bool get canStop => true;

  @override
  Future<bool> stop(Routine routine) => _line.attempt(() async {
    final wasRunning = await _line.api.jobs.cancelRun(
      routine.id,
      profile: routine.agentId,
    );
    changed();
    return wasRunning;
  });

  @override
  bool get canLimitRuns => true;

  @override
  Future<void> markRead(Routine routine) => _line.attempt(() async {
    final unread = {
      for (final item in await _inbox(routine.agentId))
        if (item.jobId == routine.id && item.isUnread && !item.isRunning)
          item.sessionId,
      for (final run in await runs(routine))
        if (run.isUnread && run.result != RoutineResult.running) run.id,
    };
    for (final id in unread) {
      await _line.gateway.automations.markRead(id, profile: routine.agentId);
    }
    if (unread.isNotEmpty) changed();
  });

  @override
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20}) =>
      _line.attempt(() async {
        final inbox = _inbox(routine.agentId);
        final rows = await _line.api.jobs.runs(
          routine.id,
          profile: routine.agentId,
          limit: limit,
        );
        final delivered = {
          for (final item in await inbox) item.sessionId: item,
        };
        return [
          for (final row in rows)
            runOf(
              row,
              machineId: _machineId,
              agentId: routine.agentId,
              delivered: delivered[row.id],
            ),
        ]..sort(
          (a, b) => switch ((b.startedAt, a.startedAt)) {
            (final later?, final earlier?) => later.compareTo(earlier),
            _ => 0,
          },
        );
      });

  Future<T> _withSocket<T>(
    Future<T> Function() rest,
    Future<T> Function() socket,
  ) async {
    try {
      return await rest();
    } on HermesUnsupported {
      return socket();
    }
  }

  void close() => _all.close();
}
