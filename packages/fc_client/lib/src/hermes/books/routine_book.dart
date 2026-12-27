import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:logging/logging.dart';

import '../../api/live.dart';
import '../../api/routines.dart';
import '../../api/trouble.dart';
import '../line.dart';
import '../listened.dart';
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
        _all.value = List.unmodifiable(await _jobs());
      } on Object {
        _isStale = true;
        rethrow;
      }
    } while (_readAgain);
  }

  Future<List<Routine>> _jobs() async {
    List<Routine> of(List<HermesCronJob> jobs, String agentId) => [
      for (final job in jobs)
        routineOf(job, machineId: _machineId, agentId: agentId),
    ];
    try {
      return of(await _line.api.jobs.list(), _profiles().first);
    } on HermesUnsupported {
      return [
        for (final profile in _profiles())
          ...of(
            await _line.gateway.automations.jobs(profile: profile),
            profile,
          ),
      ];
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
    _show(created);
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
          saved = routineOf(
            await _line.api.jobs.update(
              routine.id,
              fields,
              profile: routine.agentId,
            ),
            machineId: _machineId,
            agentId: routine.agentId,
          );
          _show(saved);
        }
        if (draft.isEnabled != routine.isEnabled) {
          saved = await _switch(saved, isEnabled: draft.isEnabled);
        }
        return saved;
      });

  @override
  Future<void> setEnabled(Routine routine, {required bool enabled}) =>
      _line.attempt(() => _switch(routine, isEnabled: enabled));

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
    );
    _show(next);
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
    _all.value = List.unmodifiable([
      for (final other in _all.value)
        if (!_isSame(other, routine)) other,
    ]);
  });

  @override
  Future<void> run(Routine routine) => _line.attempt(() async {
    await _withSocket(
      () => _line.api.jobs.trigger(routine.id, profile: routine.agentId),
      () => _line.gateway.automations.runNow(routine.id, requestId: newUuid()),
    );
    changed();
  });

  @override
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20}) =>
      _line.attempt(() async {
        final rows = await _line.api.jobs.runs(
          routine.id,
          profile: routine.agentId,
          limit: limit,
        );
        return [
          for (final row in rows)
            runOf(row, machineId: _machineId, agentId: routine.agentId),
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

  static bool _isSame(Routine a, Routine b) =>
      a.id == b.id && a.agentId == b.agentId;

  /// Puts [routine] where it was, or at the end.
  void _show(Routine routine) {
    final rows = _all.value;
    final isKnown = rows.any((other) => _isSame(other, routine));
    _all.value = List.unmodifiable([
      for (final other in rows) _isSame(other, routine) ? routine : other,
      if (!isKnown) routine,
    ]);
  }

  void close() => _all.close();
}
