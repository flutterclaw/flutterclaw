import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../../api/cron.dart';
import '../../api/host.dart';
import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../store/cron_event_store.dart';
import '../../tools/files/workspace_path.dart';
import '../../tools/net/safe_http.dart';
import 'cron_chain.dart';
import 'cron_notices.dart';
import 'cron_record.dart';
import 'cron_result.dart';
import 'cron_trigger_host.dart';
import 'mail_look.dart';
import 'trigger_looks.dart';
import 'trigger_watch.dart';

final Logger _log = Logger('fc.cron');

/// Notices what routines wait for, stores it, and starts a run for what is
/// stored. A model is never asked before there is something.
///
/// Whatever happens is on disk first and has a job that is due next. So it
/// waits for a phone that is too empty, survives the end of the process, and
/// makes one run of several things that happen at once.
final class LocalCronTriggers implements CronTriggers {
  LocalCronTriggers(this._kernel, this._host, {SafeHttp? http})
    : _looks = TriggerLooks(_kernel, _host, http: http);

  /// A phone near the border of a place seems to come and go, and one that does
  /// not lie well on its charger is connected again and again. Within this time
  /// it counts once, for coming and for going each.
  static const Duration wobble = Duration(minutes: 10);

  /// The systems do not watch more places for one app.
  static const int maxPlaces = 20;

  final Kernel _kernel;
  final CronTriggerHost _host;
  final TriggerLooks _looks;
  late final TriggerWatch _watch = TriggerWatch(
    _kernel,
    onCharger: _chargerConnected,
    onCrossing: _crossed,
    isEnabled: () => _host.isEnabled,
  );

  CronEventStore get _events => _kernel.store.cronEvents;

  void start() {
    _looks.start();
    // A key that was given up may live on in a backup.
    if (_kernel.store.isCopy) _events.forgetHooks();
    _watch.start();
  }

  Future<void> stop() async {
    _looks.stop();
    await _watch.stop();
  }

  void statusChanged() => _watch.statusChanged();

  /// Routines may have been turned on or off.
  void configChanged() => _watch.placesChanged();

  /// Refuses a schedule that this phone or [agentId] cannot have.
  void check(CronSchedule schedule, {required String agentId, String? jobId}) {
    if (schedule is! RunWhen) return;
    switch (schedule.trigger) {
      case FileChanged(:final path):
        try {
          WorkspacePaths(requireAgent(_kernel, agentId).workspace)
              .resolve(path);
        } on WorkspacePathException catch (error) {
          throw invalid('schedule', error.message);
        }
      case PlaceCrossed():
        if (_kernel.host.status.placeAccess == PlaceAccess.unsupported) {
          throw invalid('schedule', 'This phone cannot watch places.');
        }
        final others = _watch.placeJobs.where((job) => job.id != jobId);
        if (others.length >= maxPlaces) {
          throw invalid('schedule', 'There are already $maxPlaces places.');
        }
      case MailCame(:final account):
        if (mailAccountFor(_kernel, account) == null) {
          throw invalid(
            'schedule',
            account == null
                ? 'No email account is set up.'
                : 'There is no email account $account.',
          );
        }
      case final RoutineEnded trigger:
        checkChain(_kernel, trigger, agentId: agentId, jobId: jobId);
      case PageChanged() ||
          WebhookCame() ||
          MessageCame() ||
          ChargerConnected():
    }
  }

  /// A job was made, changed or deleted. With [startsOver] nothing that was seen
  /// before counts any more.
  void edited(CronJob job, {required bool startsOver}) {
    _watch.placesChanged();
    if (_kernel.store.cron.find(job.id) == null || !startsOver) return;
    final hookHash = _events.watch(job.id)?.hookHash;
    _kernel.store.transaction(() {
      _events
        ..drop(job.id)
        ..saveWatch(
          job.id,
          CronWatch(hookHash: job.schedule is RunWhen ? hookHash : null),
        );
    });
    if (job.state != CronJobState.active) return;
    // The first look only shows what later ones are compared with.
    if (job.schedule case RunWhen(trigger: final LooksAgain trigger)) {
      unawaited(_looks.look(job, trigger));
    }
  }

  @override
  TriggerState stateOf(String jobId) {
    final watch = _events.watch(jobId);
    return TriggerState(
      lookedAt: watch?.lookedAt,
      changedAt: watch?.changedAt,
      problem: switch (_kernel.store.cron.find(jobId)) {
        CronJob(schedule: RunWhen(trigger: PlaceCrossed())) => _placeProblem,
        CronJob(schedule: RunWhen(trigger: final RoutineEnded trigger)) =>
          brokenChain(_kernel, trigger),
        _ => watch?.problem,
      },
      hasHookKey: watch?.hookHash != null,
    );
  }

  String? get _placeProblem => switch (_kernel.host.status.placeAccess) {
    PlaceAccess.granted => null,
    PlaceAccess.denied => _kernel.say(
      'FlutterClaw may not see at all times where the phone is, so it cannot '
      'notice this place.',
    ),
    PlaceAccess.unsupported => _kernel.say('This phone cannot watch places.'),
  };

  @override
  Future<LookAnswer> lookNow(String jobId) async {
    final job =
        _kernel.store.cron.find(jobId) ??
        (throw notFound('id', 'No job "$jobId".'));
    return switch (job.schedule) {
      // The yes to the address comes with turning the routine on.
      RunWhen(trigger: PageChanged(isHome: true))
          when job.state != CronJobState.active =>
        throw invalid(
          'id',
          'This job watches a page in the network of the user and does not run '
              'at the moment. Resume it first.',
        ),
      RunWhen(trigger: final LooksAgain trigger) => _looks.lookNow(
        job,
        trigger,
      ),
      _ => throw invalid(
        'id',
        'This job watches no page, no file and no inbox.',
      ),
    };
  }

  @override
  Future<LookAnswer?> firstLook(String jobId) => _looks.firstLook(jobId);

  // What comes from outside.

  @override
  Future<String> renewHookKey(String jobId) async {
    final job =
        _kernel.store.cron.find(jobId) ??
        (throw notFound('id', 'No job "$jobId".'));
    if (job.schedule case RunWhen(trigger: WebhookCame())) {
      final key = randomToken();
      _events.setHookHash(jobId, _hashOf(key));
      _host.changed(job);
      return key;
    }
    throw invalid('id', 'This job does not wait for a webhook.');
  }

  static String _hashOf(String key) => '${sha256.convert(utf8.encode(key))}';

  @override
  bool isHookKey(String jobId, String key) {
    final hash = _events.watch(jobId)?.hookHash;
    // The same work for a routine that does not exist.
    return constantTimeEquals(_hashOf(key), hash ?? _hashOf(jobId)) &&
        hash != null;
  }

  @override
  HookAnswer receiveHook(
    String jobId, {
    required String key,
    required String body,
    String? eventId,
  }) {
    final job = _kernel.store.cron.find(jobId);
    if (job == null || !isHookKey(jobId, key)) return HookAnswer.refused;
    if (job.schedule case RunWhen(trigger: WebhookCame())) {
      if (!_host.isEnabled || job.state != CronJobState.active) {
        return HookAnswer.off;
      }
      final isStored = _happened(
        job,
        CronEvent(
          key: 'webhook:${eventId ?? randomHex(12)}',
          at: _kernel.now,
          source: 'webhook',
          headline: 'A program sent this to the webhook of the job:',
          content: body.trim().isEmpty ? '(nothing in it)' : body.trim(),
        ),
      );
      return isStored ? HookAnswer.accepted : HookAnswer.full;
    }
    return HookAnswer.refused;
  }

  @override
  void messageCame(ChatMessage message) {
    if (!_host.isEnabled) return;
    for (final job in _kernel.store.cron.jobs()) {
      if (job.schedule case RunWhen(trigger: final MessageCame trigger)
          when job.state == CronJobState.active && _fits(message, trigger)) {
        _happened(
          job,
          CronEvent(
            key: 'message:${message.channel}:${message.chat}:${message.id}',
            at: _kernel.now,
            source: message.channel,
            headline: 'This message came in a messenger:',
            content: [
              if (message.sender.isNotEmpty) 'From: ${message.sender}',
              'Chat: ${message.chatName} (${message.channel}, ${message.chat})',
              message.text,
            ].join('\n'),
          ),
        );
      }
    }
  }

  static bool _fits(ChatMessage message, MessageCame trigger) =>
      (trigger.channel == null || trigger.channel == message.channel) &&
      (trigger.chat == null || trigger.chat == message.chat) &&
      message.text.toLowerCase().contains((trigger.text ?? '').toLowerCase());

  void _chargerConnected() {
    if (!_host.isEnabled) return;
    for (final job in _kernel.store.cron.jobs()) {
      if (job
          case CronJob(
            schedule: RunWhen(trigger: ChargerConnected()),
            state: CronJobState.active,
          )
          when !_isClose(_events.watch(job.id)?.changedAt, _kernel.now)) {
        _happened(
          job,
          CronEvent(
            key: 'charger:${_kernel.now.microsecondsSinceEpoch}',
            at: _kernel.now,
            source: 'phone',
            headline: 'The phone was connected to a charger.',
          ),
        );
      }
    }
  }

  void _crossed(PlaceCrossing crossing) {
    final job = _kernel.store.cron.find(crossing.placeId);
    if (job?.schedule case RunWhen(trigger: final PlaceCrossed trigger)
        when _host.isEnabled &&
            job!.state == CronJobState.active &&
            trigger.move.counts(isInside: crossing.isInside)) {
      final place = trigger.name.isEmpty ? 'the place' : '"${trigger.name}"';
      final headline = crossing.isInside
          ? 'The phone arrived at $place.'
          : 'The phone left $place.';
      if (_isClose(_events.lastTime(job.id, headline), crossing.at)) return;
      _happened(
        job,
        CronEvent(
          key: 'place:${crossing.id}',
          at: crossing.at,
          source: 'phone',
          headline: headline,
        ),
      );
    }
  }

  static bool _isClose(DateTime? last, DateTime at) =>
      last != null && at.difference(last).abs() < wobble;

  /// Stores [event] and plans its run. False when too much waits already.
  bool _happened(CronJob job, CronEvent event) {
    if (_events.waitingCount(job.id) >= maxWaitingEvents) {
      _log.warning('Too much waits for the job ${job.id}.');
      return false;
    }
    final isNew = _kernel.store.durable(() {
      if (!_events.add(job.id, readableEvent(_kernel, job, event))) {
        return false;
      }
      _events.noteChange(job.id, event.at);
      if (job.nextRunAt == null) {
        _kernel.store.cron.save(planWaiting(_kernel, job));
      }
      return true;
    });
    if (isNew) _host.changed(job, isDue: true);
    return true;
  }

  // What is due.

  /// Runs [job] for what has happened, or looks whether something did.
  void due(CronJob job) {
    final cron = _kernel.store.cron;
    final next = _host.nextTime(job);
    final events = _events.waiting(job.id);
    // What waits is planned again when the run ends.
    if (_host.isRunning(job.id)) return _plan(job, next);
    final opensAt = _limitOf(job);
    if (opensAt != null) {
      _plan(job, next ?? (events.isEmpty ? null : opensAt));
      return _tellLimit(job, opensAt);
    }
    if (events.isEmpty) {
      _plan(job, next);
      if (job.schedule case RunWhen(trigger: final LooksAgain trigger)) {
        unawaited(_looks.look(job, trigger));
      }
      return;
    }
    final depth = events.map((event) => event.depth).reduce(max);
    final now = _kernel.now;
    final id = randomHex(8);
    final run = _kernel.store.durable(() {
      cron.save(job.copyWith(nextRunAt: next));
      final run = cron.beginRun(
        id: id,
        jobId: job.id,
        requestId: 'event:$id',
        scheduledFor: job.nextRunAt!,
        now: now,
        depth: depth,
      );
      _events.take(job.id, id);
      if (depth <= maxCronDepth) return run;
      cron.endRun(
        id,
        status: CronResult.missed,
        now: now,
        error: _kernel.say(
          'Routines set each other off {count} times in a row, so this one was '
          'left out.',
          {'count': depth},
        ),
      );
      return null;
    });
    _host.changed(job);
    if (run != null) _host.launch(job, run);
  }

  void _plan(CronJob job, DateTime? at) =>
      _kernel.store.cron.save(job.copyWith(nextRunAt: at));

  /// When [job] may run again, or null when it may now.
  DateTime? _limitOf(CronJob job) {
    const day = Duration(days: 1);
    final most = _kernel.setting('cron.event_runs_per_day', 50);
    final starts = _kernel.store.cron.startsSince(
      job.id,
      _kernel.now.subtract(day),
    );
    return starts.length < most
        ? null
        : starts[starts.length - most].add(day + const Duration(seconds: 1));
  }

  /// Once for each time, not for everything that happens until then.
  void _tellLimit(CronJob job, DateTime opensAt) {
    final told = _events.watch(job.id)?.limitedUntil;
    if (told != null && told.isAfter(_kernel.now)) return;
    _events.limit(job.id, opensAt);
    _host.changed(job);
    showCronNotice(
      _kernel,
      NoticeKind.failure,
      job,
      _kernel.say(
        'It ran as often as it may in one day. What happens until then waits.',
      ),
    );
  }

  /// Nothing that waits for [job] in a restored copy is done here.
  void skipPast(CronJob job, String reason) {
    final now = _kernel.now;
    final id = randomHex(8);
    _kernel.store.transaction(() {
      _plan(job, _host.nextTime(job));
      if (_events.waitingCount(job.id) == 0) return;
      _kernel.store.cron.beginRun(
        id: id,
        jobId: job.id,
        requestId: 'event:$id',
        scheduledFor: job.nextRunAt ?? now,
        now: now,
      );
      _events.take(job.id, id);
      _kernel.store.cron.endRun(
        id,
        status: CronResult.missed,
        now: now,
        error: reason,
      );
    });
  }
}
