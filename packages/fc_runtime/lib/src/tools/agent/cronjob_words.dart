import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

import '../../api/channel.dart';
import '../../api/cron.dart';
import '../../api/tool.dart';
import '../../kernel/zones.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import 'message_targets.dart';

final JsonMap cronjobParameters = schema(
  {
    'action': oneOf(
      const [
        'create', 'list', 'update', 'pause', 'resume', 'remove', 'run', //
        'stop', 'runs', 'look',
      ],
      "What to do. create needs a prompt and schedule or when; 'list' with a "
      "job_id shows one job with its whole prompt; 'run' starts a job "
      "now and 'stop' ends its run; 'runs' shows how the last runs went; 'look' "
      'says whether what a job watches (page, file or mail) has changed since the '
      'last look, without running it.',
    ),
    'job_id': text('The job, for everything but create and list.'),
    'schedule': text(
      "'in 30m' or '2027-06-01T09:00' for once; 'every 2h', 'weekdays at "
      "9am' or cron syntax such as '0 9 * * *' for again and again; "
      "'manual' for only when the user starts it.",
    ),
    'when': whenParameter,
    'prompt': text(
      'The task. In update it replaces the whole task, so read all of it first '
      'and keep what should stay. For run: something to add this time only.',
    ),
    'prompt_id': text(
      'For update with a prompt, when the present one is long: what list with '
      'the job_id shows next to it.',
    ),
    'name': text('A short name.'),
    'repeat': integer(
      'Number of runs after which the job ends; 0 for no end.',
      min: 0,
    ),
    'timezone': text(
      "Such as 'Europe/Madrid'. If left out, that of the phone; update keeps "
      "the one the job has, and '' takes it away.",
    ),
    'deliver': text(
      "Where the answer goes: 'telegram:12345' or another chat, or 'local' "
      'to keep it in the app. The current chat if left out.',
    ),
    'skills': list(text(), 'Skills to load before the prompt.'),
    'enabled_toolsets': list(
      text(),
      'Tools or toolsets the job may use without asking, such as calendar, '
      'contacts, location, send_message or email, or a connected service by its '
      'name. A run cannot ask, so what it needs of these and does not find here '
      'is refused. Name only what the prompt needs, and single tools where they '
      'are enough.',
    ),
    'apps': list(
      text(),
      'Other apps of the phone the job uses with the tool screen. The user '
      'allows them on the same card, because a run cannot ask.',
    ),
    'people': list(
      text(),
      'To whom the job writes in these apps, as the app calls them.',
    ),
  },
  required: ['action'],
);

/// The same names as in the JSON of a `CronTrigger`.
final JsonMap whenParameter = object(
  {
    'event': oneOf(
      const [
        'page', 'file', 'mail', 'webhook', 'message', 'arrive', 'leave', //
        'both', 'charger', 'after',
      ],
      'page: the text of a web page changed (url). file: a file of the '
      'workspace changed (path). mail: an email came (from, text in the '
      'subject, account). webhook: a program sent something. message: '
      'somebody wrote in a messenger (channel, chat, text). arrive, leave and '
      'both: the phone comes to a place, leaves it, or either (name, latitude, '
      'longitude). charger: the phone was plugged in. after: another job '
      '(job_id) ended well; this one gets its answer.',
    ),
    'job_id': text('For after: the job that runs before.'),
    'url': text(),
    'home': flag(
      'The page is in the network of the user, such as http://192.168.1.1/ or '
      'http://nas.local/. The user has to agree to the address each time.',
    ),
    'path': text(),
    'text': text(
      'For page, file, mail and message: only what has this text in it counts.',
    ),
    'minutes': integer(
      'For page, file and mail: how often to look. Every look costs battery; the '
      'task runs only after a change.',
      min: CronTrigger.fastestPace.inMinutes,
      fallback: CronTrigger.defaultPace.inMinutes,
    ),
    'from': text('For mail: a part of the name or address of the sender.'),
    'account': text(
      'For mail: the address of the account; the first if left out.',
    ),
    'channel': text("Such as 'telegram'; any messenger if left out."),
    'chat': text('Id of a chat; any chat if left out.'),
    'name': text('What the user calls the place.'),
    'latitude': const {'type': 'number'},
    'longitude': const {'type': 'number'},
    'radius': integer(
      'In meters.',
      min: CronTrigger.smallestRadius.round(),
      fallback: CronTrigger.defaultRadius.round(),
    ),
  },
  required: ['event'],
  description:
      'Instead of schedule: what has to happen for the job to run. The run is '
      'told what happened.',
);

const String whenProblem =
    'Cannot read when. page needs url, file needs path, after needs job_id; '
    'arrive, leave and both need latitude and longitude; mail, webhook, message '
    'and charger need nothing more.';

/// After how many runs the routine of a call ends, or null for never. Without a
/// number that stays what it is, [present].
int? repeatIn(JsonMap arguments, {int? present}) =>
    switch (arguments.integer('repeat')) {
      null => present,
      final runs when runs > 0 => runs,
      _ => null,
    };

/// The same for the card, if the call says anything about it. [present] is that
/// of the routine it changes.
String? shownRepeat(JsonMap arguments, Phrases say, {int? present}) =>
    arguments.integer('repeat') == null
    ? null
    : switch (repeatIn(arguments)) {
        final runs? => say('Number of runs: {count}', {'count': runs}),
        null when present != null => say('Runs until you stop it'),
        null => null,
      };

/// Tells an agent that changed the number of runs of [before], which had ended
/// because of it, that this alone does not start it.
String? staysOver(JsonMap arguments, CronJob before) =>
    switch (before.repeatLimit) {
      final limit?
          when before.state == CronJobState.completed &&
              before.runCount >= limit &&
              arguments.integer('repeat') != null =>
        'The routine had reached its number of runs and is still finished. '
            'Call resume with job_id "${before.id}" to start it again.',
      _ => null,
    };

/// What a call does to the routine [name], for its card.
String cronjobDeed(Phrases say, String action, String name) => switch (action) {
  'create' when name.isEmpty => say('Create a routine'),
  'create' => say('Create a routine: {name}', {'name': name}),
  'update' => say('Change a routine: {name}', {'name': name}),
  'remove' => say('Delete a routine: {name}', {'name': name}),
  'run' => say('Run a routine now: {name}', {'name': name}),
  'pause' => say('Pause a routine: {name}', {'name': name}),
  'resume' => say('Resume a routine: {name}', {'name': name}),
  'stop' => say('Stop a routine: {name}', {'name': name}),
  'runs' => say('Look at past runs: {name}', {'name': name}),
  'look' => say('Look whether something changed: {name}', {'name': name}),
  _ => say('Look at the routines'),
};

/// How much of a task is shown where only one of many things is asked for.
const int _shownPrompt = 300;

/// Stands for the exact text of a task. Whoever gives it has read all of it.
String _promptIdOf(CronJob job) =>
    sha256.convert(utf8.encode(job.prompt)).toString().substring(0, 12);

/// Why the task of [job] cannot be replaced by what [arguments] say, or null.
///
/// An agent that has only seen the beginning of a long task would write a new one
/// without the rest, and nobody would notice.
String? promptProblem(CronJob job, JsonMap arguments) =>
    arguments.text('prompt') == null ||
        job.prompt.length <= _shownPrompt ||
        arguments.text('prompt_id')?.trim() == _promptIdOf(job)
    ? null
    : 'Nothing was changed. The task of "${job.name}" is '
          '${job.prompt.length} characters long, and a new prompt replaces all '
          'of it. Call "list" with job_id "${job.id}" to read it, then "update" '
          'with the whole new prompt and the prompt_id that is shown there.';

/// Says by which clock the times of an answer are written. They are those of the
/// clock the user sees, because small models repeat them as they are, and each
/// has its offset, so that `schedule` of a later call understands it.
JsonMap _timesIn(String? phoneZone) => {'times_in': zoneOrUtc(phoneZone).name};

JsonMap _shownSchedule(CronSchedule schedule, String? phoneZone) =>
    switch (schedule) {
      RunOnce(:final at) => {
        'kind': 'once',
        'at': isoClock(at, zoneOrUtc(phoneZone)),
      },
      RunOnCron(:final expression, :final timeZone) => withoutNulls({
        'kind': 'cron',
        'expr': expression,
        'timezone': timeZone,
      }),
      RunEvery() || RunByHand() || RunWhen() => schedule.toJson(),
    };

/// How many of the routines that are finished `list` shows. They stay for the
/// user to look at, so they become more and more.
const int _shownFinished = 10;

/// The routines of an agent, as `list` shows them: what is still to come, and
/// of the rest what was last.
String cronjobList(
  List<CronJob> jobs, {
  required String? phoneZone,
  required UnsentAnswer? Function(CronJob job) unsentOf,
  bool whole = false,
}) {
  DateTime endOf(CronJob job) => job.lastRunAt ?? job.createdAt;
  final finished = [
    for (final job in jobs)
      if (job.state == CronJobState.completed) job,
  ]..sort((a, b) => endOf(b).compareTo(endOf(a)));
  final more = finished.length - _shownFinished;
  return canonicalJson({
    'jobs': [
      for (final job
          in jobs
              .where((job) => job.state != CronJobState.completed)
              .followedBy(finished.take(_shownFinished)))
        _cronjobView(
          job,
          phoneZone: phoneZone,
          whole: whole,
          unsent: unsentOf(job),
        ),
    ],
    if (more > 0) 'not_shown': '$more older ones that are finished',
    ..._timesIn(phoneZone),
  });
}

/// What the model gets to know about [job], with the [whole] task or only its
/// beginning. [isKnown] says that the model has just written the task itself.
/// [unsent] is what became of its last answer when its chat does not have it.
JsonMap _cronjobView(
  CronJob job, {
  required String? phoneZone,
  bool whole = false,
  bool isKnown = false,
  UnsentAnswer? unsent,
}) {
  final isLong = job.prompt.length > _shownPrompt;
  String? shown(DateTime? at, [String? zone]) =>
      at == null ? null : isoClock(at, zoneOrUtc(zone ?? phoneZone));
  return withoutNulls({
    'job_id': job.id,
    'name': job.name,
    'prompt': whole || !isLong ? job.prompt : oneLine(job.prompt, _shownPrompt),
    if (isLong && !whole)
      'prompt_cut':
          'This is only the beginning of ${job.prompt.length} characters. '
          'Call list with this job_id for all of it.',
    if (isLong && (whole || isKnown)) 'prompt_id': _promptIdOf(job),
    'schedule': _shownSchedule(job.schedule, phoneZone),
    'state': job.state.name,
    'next_run_at': shown(job.nextRunAt),
    if (job.schedule case RunOnCron(:final timeZone?)
        when timeZone != phoneZone)
      'next_run_there': shown(job.nextRunAt, timeZone),
    'last_run_at': shown(job.lastRunAt),
    'last_status': job.lastStatus,
    'last_error': job.lastError,
    'last_delivery': _deliveryView(unsent),
    'deliver': job.deliver == null ? 'local' : addressOf(job.deliver!),
    'repeat': job.repeatLimit,
    'runs': job.runCount,
    'skills': job.skills.isEmpty ? null : job.skills,
    'enabled_toolsets': job.toolsets,
  });
}

String _toldOf(CronJob job, String? phoneZone, {required bool isKnown}) =>
    canonicalJson({
      ..._cronjobView(job, phoneZone: phoneZone, isKnown: isKnown),
      ..._timesIn(phoneZone),
    });

/// The work was good. Said apart from it, so that nobody runs the job again only
/// to send what is there already.
JsonMap? _deliveryView(UnsentAnswer? unsent) => unsent == null
    ? null
    : withoutNulls({
        'status': switch (unsent.status) {
          DeliveryStatus.failed => 'failed: the user has not got this result',
          DeliveryStatus.unknown => 'unknown: the result may have arrived',
          _ => 'waiting',
        },
        'channel': unsent.channel,
        'reason': unsent.reason == null ? null : oneLine(unsent.reason!, 200),
      });

/// What the model hears after [job] was stored. [missing] are tools that its
/// task needs and that it may not use. [look] tells what the first look found.
ToolResult cronjobSaved(
  CronJob job,
  String verb,
  String summary, {
  required String? phoneZone,
  bool isKnown = false,
  List<String> notes = const [],
  List<String> missing = const [],
  ({String text, String quote})? look,
}) => ToolResult(
  text: [
    '$verb: ${_toldOf(job, phoneZone, isKnown: isKnown)}',
    ...notes,
    if (job.schedule case RunWhen(trigger: WebhookCame()))
      'The address and the key for it are on the page of the routine in '
          'the app. Only the user can see them.',
    if (missing.isNotEmpty)
      'A run may not use ${missing.join(', ')} yet, and nobody can be asked '
          'then. If the task needs it, call update now with job_id '
          '"${job.id}" and enabled_toolsets '
          '${canonicalJson([...?job.toolsets, ...missing])}: the user '
          'allows it on the card of that call.',
    ?look?.text,
  ].join('\n'),
  quote: look?.quote ?? '',
  summary: summary,
  data: {'job_id': job.id},
);

/// The last [runs] of a job, as a model reads them.
ToolResult cronjobRuns(
  List<CronRun> runs, {
  required String? phoneZone,
  required UnsentAnswer? Function(CronRun run) unsentOf,
}) {
  final zone = zoneOrUtc(phoneZone);
  return ToolResult(
    text: canonicalJson({
      ..._timesIn(phoneZone),
      'runs': [
        for (final run in runs)
          withoutNulls({
            'status': run.status,
            'scheduled_for': isoClock(run.scheduledFor, zone),
            'ended_at': run.endedAt == null
                ? null
                : isoClock(run.endedAt!, zone),
            'summary': run.summary == null ? null : oneLine(run.summary!, 300),
            'error': run.error,
            'delivery': _deliveryView(unsentOf(run)),
            'session_id': run.sessionId,
          }),
      ],
    }),
  );
}

/// Says at once whether the page or file that a new routine watches can be read,
/// and what it is: otherwise the user would wait for a page that only asks to
/// sign in.
({String text, String quote}) firstLookWords(
  LookAnswer? answer,
) => switch (answer) {
  null => (
    text: 'It has not looked yet. The first look comes later.',
    quote: '',
  ),
  LookAnswer(outcome: LookOutcome.unseen, :final text) => (
    text:
        'The first look could not read it: $text It tries again at every '
        'look and pauses when that goes on for a day. Tell the user, or find '
        'an address that can be read.',
    quote: '',
  ),
  LookAnswer(text: '') => (
    text: 'The first look found nothing in it yet.',
    quote: '',
  ),
  LookAnswer(:final text) => (
    text:
        'The first look read ${text.length} characters. They begin as '
        'below. If that is not what the user wants to be told about, such as '
        'a login or a notice about cookies, say so or find another address.',
    quote: safeHead(text, 600),
  ),
};

/// What a look at what the job called [name] watches found.
ToolResult cronjobLook(LookAnswer answer, String name, ToolContext context) {
  final names = {'name': name};
  return switch (answer.outcome) {
    LookOutcome.unseen => throw ToolFailure(answer.text),
    LookOutcome.first => ToolResult(
      text: [
        'There is nothing to compare with yet.',
        if (answer.text.isNotEmpty)
          'This is there now:\n\n${safeHead(answer.text, 600)}',
      ].join(' '),
      summary: context.say('Nothing to compare with yet: {name}', names),
    ),
    LookOutcome.same => ToolResult(
      text: 'Nothing has changed since the last look.',
      summary: context.say('Nothing new: {name}', names),
    ),
    LookOutcome.own => ToolResult(
      text: 'Only the routine itself changed it, which does not count.',
      summary: context.say('Nothing new: {name}', names),
    ),
    LookOutcome.changed => ToolResult(
      text:
          'It has changed since the last look. The task did not run; it does '
          'at the next regular look, or with action "run".\n\n${answer.text}',
      summary: context.say('Something changed: {name}', names),
    ),
  };
}
