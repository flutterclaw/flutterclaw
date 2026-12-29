import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../api/host.dart';
import 'legacy_files.dart';
import 'lived_home.dart';
import 'migration.dart' show LegacySource;
import 'migration_failure.dart';
import 'migration_journal.dart';
import 'migration_progress.dart';
import 'migration_report.dart';
import 'new_home.dart';
import 'rest_of_agents.dart';
import 'rest_of_chats.dart';
import 'rest_of_documents.dart';
import 'rest_of_groups.dart';
import 'rest_of_messengers.dart';
import 'rest_of_routines.dart';
import 'rest_of_services.dart';
import 'rest_of_settings.dart';
import 'rest_of_tools.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';
import 'secret_transfer.dart';

final Logger _log = Logger('fc.migration');

/// Brings into [home] what the migration of 2.0.0, which made it, had to leave
/// behind in [from]. What the user has done since counts more: nothing that they
/// changed or deleted comes back.
///
/// Call it when [isRestMissing] says so, before anything opens [home]. It
/// happens once, also when nothing was left behind or the old data is gone.
///
/// The app may die at any point. Until everything is known nothing changes. Then
/// `state.db` gets its part together with a note of what is to be done in the
/// files, and the next call goes on from there. The only error is
/// [MigrationPostponed]: the home can be used as it is, and a later attempt may
/// succeed.
Future<void> moveRestIn({
  required LegacySource from,
  required String home,
  required SecretStore secrets,
  Clock clock = const SystemClock(),
}) async {
  var isCounted = false;
  try {
    if (!isRestMissing(home)) return;
    final report = readMigrationReport(home)!;
    final files = LegacyFiles.open(from.directory, onUnreadable: (_) {});
    files?.requireAccess();
    final tries = countTryForRest(home);
    isCounted = true;
    // Whatever has ended the app every time would do it again.
    final canBegin = files != null && tries <= _maxTries;
    // Something begun is finished in any case. It is little, and has as many
    // tries of its own.
    if (!canBegin && (tries == 1 || tries > 2 * _maxTries)) {
      return writeMigrationReport(home, report);
    }
    final lived = LivedHome.open(home, first: report);
    try {
      final move = _RestMove(from, lived, secrets, report, clock);
      await move.run(canBegin ? files : null);
    } finally {
      lived.close();
    }
  } on Object catch (error, stack) {
    final reason = postponementFor(error);
    // That was not the fault of the data.
    if (reason != null && isCounted) _forgetTry(home);
    final postponed =
        reason ?? const MigrationPostponed(MigrationObstacle.unexpected);
    _log.severe(
      'The rest of version 1 was postponed: ${postponed.reason.name} '
      '(${error.runtimeType})',
    );
    _log.fine('Postponed at', null, stack);
    Error.throwWithStackTrace(postponed, stack);
  }
}

const int _maxTries = 3;

void _forgetTry(String home) {
  try {
    forgetTryForRest(home);
  } on FileSystemException catch (error) {
    _log.warning('migration.json: ${error.osError?.errorCode}');
  }
}

final class _RestMove {
  _RestMove(this._from, this._home, this._secrets, this._first, this._clock);

  /// In `state.db`: what is left to do in the files.
  static const String _pending = 'migration.rest';

  final LegacySource _from;
  final LivedHome _home;
  final SecretStore _secrets;
  final MigrationReport _first;
  final Clock _clock;
  final MigrationJournal _journal = MigrationJournal();

  /// Goes on with what was begun, or begins with [files] if there are any.
  Future<void> run(LegacyFiles? files) async {
    var rest = RestOfFiles.tryParse(_home.meta.read(_pending));
    if (rest == null && files != null) rest = await _begin(files);
    rest?.applyTo(_home.path);
    writeMigrationReport(_home.path, rest?.report ?? _first);
    _home.meta.write(_pending, null);
  }

  /// Finds out what is missing, and stores what belongs into the keychain and
  /// into `state.db`. From then on there is no way back.
  Future<RestOfFiles> _begin(LegacyFiles files) async {
    final plan = await _plan(files);
    final wrong = plan.dropInvalid(_home.config);
    if (wrong.isNotEmpty) _log.severe('Settings were left out: $wrong');
    final keychain = SecretTransfer(_from.readSecret, _journal);
    plan.secrets.forEach(keychain.keep);
    await keychain.storeIn(_secrets);
    final rest = plan.files(_first, now: _clock.now().toUtc());
    _home.db.durable(() {
      plan.routines.forEach(_home.cron.save);
      plan.rules.forEach(_home.rules.add);
      for (final (:id, :columns) in plan.chats) {
        _home.sessions.update(id, columns);
      }
      plan.meta.forEach(_home.meta.write);
      _home.meta.write(_pending, rest.text);
    });
    _log.info(
      'More of version 1 was brought over: '
      '${rest.report.later?.counts.toJson() ?? 'nothing to tell'}',
    );
    return rest;
  }

  Future<RestPlan> _plan(LegacyFiles files) async {
    final beside = NewHome.create(NewHome.temporaryFor(_home.path));
    try {
      final trial = await RestTrial.run(
        files: files,
        whatsAppLink: switch (_from.whatsAppDirectory) {
          final directory? => LegacyFiles.open(directory, onUnreadable: (_) {}),
          null => null,
        },
        lived: _home,
        home: beside,
        secrets: SecretTransfer(_from.readSecret, _journal),
        journal: _journal,
        pace: Pace(_clock, null),
        now: _clock.now().toUtc(),
      );
      final messengers = RestOfMessengers(trial, _home, _readSecret);
      await messengers.find();
      final all = RestPlan();
      for (final part in <FutureOr<void> Function(RestPlan plan)>[
        (plan) => RestOfAgents(trial, _home, plan, _readSecret).run(),
        (plan) => RestOfDocuments(trial, _home, plan).run(),
        (plan) => RestOfSettings(trial, _home, plan, _readSecret).run(),
        (plan) => RestOfServices(trial, _home, plan, _readSecret).run(),
        (plan) => RestOfTools(trial, _home, plan).run(),
        messengers.run,
        (plan) => RestOfGroups(trial, _home, plan, messengers.settings).run(),
        (plan) => RestOfChats(trial, _home, plan).run(),
        (plan) =>
            RestOfRoutines(trial, _home, plan, all, messengers.settings).run(),
      ]) {
        final plan = RestPlan();
        try {
          await part(plan);
          all.add(plan);
        } on Object catch (error, stack) {
          final postponed = postponementFor(error);
          if (postponed != null) Error.throwWithStackTrace(postponed, stack);
          _log.severe('Part of version 1 was skipped: ${error.runtimeType}');
          _log.fine('Skipped at', null, stack);
        }
      }
      return all;
    } finally {
      beside.abandon();
      _discard(beside.path);
    }
  }

  Future<String?> _readSecret(String name) async {
    try {
      return await _secrets.read(name);
    } on Object catch (_, stack) {
      // The error itself could quote the entry.
      Error.throwWithStackTrace(
        const MigrationPostponed(MigrationObstacle.keychainUnavailable),
        stack,
      );
    }
  }

  static void _discard(String path) {
    try {
      NewHome.discard(path);
    } on FileSystemException catch (error) {
      // The next start does it.
      _log.warning(
        '${p.basename(path)} could not be removed: '
        '${error.osError?.errorCode}',
      );
    }
  }
}
