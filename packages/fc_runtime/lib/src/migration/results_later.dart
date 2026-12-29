import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../kernel/kernel.dart';
import 'channel_import.dart';

final Logger _log = Logger('fc.migration');

/// Results of routines that version 1 sent to the user on WhatsApp, which 2.0.0
/// did not have. They go there again as soon as WhatsApp is set up, with the old
/// link or a new one, and still only the user reads that chat.
final class ResultsLater {
  ResultsLater._(this._kernel, this._target, this._revisions);

  /// Null when nothing waits.
  static ResultsLater? of(Kernel kernel) {
    final json = tryDecodeJsonObject(kernel.store.meta.read(key));
    final target = json?.object('target');
    return target == null
        ? null
        : ResultsLater._(kernel, DeliveryTarget.fromJson(target), {
            for (final MapEntry(:key, :value)
                in (json?.object('routines') ?? const {}).entries)
              if (value is int) key: value,
          });
  }

  /// Where it is in `state.db`.
  static const String key = 'migration.results';

  /// What to store there. [revisions] are those of the routines by their ids:
  /// one that somebody has changed since is theirs.
  static String textOf(DeliveryTarget target, Map<String, int> revisions) =>
      jsonEncode({'target': target.toJson(), 'routines': revisions});

  final Kernel _kernel;
  final DeliveryTarget _target;
  final Map<String, int> _revisions;
  bool _isDone = false;

  /// To call at the start, and when the messengers have changed.
  Future<void> look() async {
    if (_isDone) return;
    final channel = asJsonMap(
      _kernel.config.value('channels.${_target.channel}'),
    );
    if (channel == null || !channel.flag('enabled')) return;
    // The agent has a number of its own, and nobody was let in yet.
    if (!ChannelImport.hasReaders(channel)) return;
    _isDone = true;
    if (ChannelImport.isOnlyForTheUser(_target, channel)) {
      for (final MapEntry(key: id, value: revision) in _revisions.entries) {
        final job = _kernel.cron.find(id);
        if (job == null || job.revision != revision || job.deliver != null) {
          continue;
        }
        try {
          await _kernel.cron.save(
            job.copyWith(deliver: _target),
            by: Principal.system,
          );
        } on RuntimeRefusal catch (error) {
          _log.warning('The results of a routine stay in the app: $error');
        }
      }
    }
    // What is left is done after the next start.
    if (_kernel.phase == RuntimePhase.stopped) return;
    _kernel.store.meta.write(key, null);
  }
}
