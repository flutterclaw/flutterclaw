import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';
import '../schema.dart';
import '../text_window.dart';
import 'message_targets.dart';

final JsonMap cronjobParameters = schema(
  {
    'action': oneOf(
      const [
        'create', 'list', 'update', 'pause', 'resume', 'remove', 'run', //
        'stop', 'runs',
      ],
      "What to do. create needs a prompt and schedule or when; 'run' starts a job "
      "now and 'stop' ends its run; 'runs' shows how the last runs went.",
    ),
    'job_id': text('The job, for everything but create and list.'),
    'schedule': text(
      "'in 30m' or '2027-06-01T09:00' for once; 'every 2h', 'weekdays at "
      "9am' or cron syntax such as '0 9 * * *' for again and again; "
      "'manual' for only when the user starts it.",
    ),
    'when': whenParameter,
    'prompt': text('The task. For run: something to add this time only.'),
    'name': text('A short name.'),
    'repeat': integer('Number of runs after which the job ends.', min: 1),
    'timezone': text(
      "Such as 'Europe/Madrid'; that of the phone if left "
      'out.',
    ),
    'deliver': text(
      "Where the answer goes: 'telegram:12345' or another chat, or 'local' "
      'to keep it in the app. The current chat if left out.',
    ),
    'skills': list(text(), 'Skills to load before the prompt.'),
    'enabled_toolsets': list(
      text(),
      'Toolsets the job may use without asking, such as messaging or '
      'calendar. Name only what the prompt needs.',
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
        'page', 'file', 'webhook', 'message', 'arrive', 'leave', 'charger', //
      ],
      'page: the text of a web page changed (url). file: a file of the '
      'workspace changed (path). webhook: a program sent something. message: '
      'somebody wrote in a messenger (channel, chat, text). arrive and leave: '
      'the phone comes to a place or leaves it (name, latitude, longitude). '
      'charger: the phone was plugged in.',
    ),
    'url': text(),
    'path': text(),
    'text': text(
      'For page, file and message: only what has this text in it counts.',
    ),
    'minutes': integer(
      'For page and file: how often to look. Every look costs battery; the '
      'task runs only after a change.',
      min: CronTrigger.fastestPace.inMinutes,
      fallback: CronTrigger.defaultPace.inMinutes,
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
    'Cannot read when. page needs url, file needs path, arrive and leave need '
    'latitude and longitude; webhook, message and charger need nothing more.';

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
  _ => say('Look at the routines'),
};

/// What the model gets to know about [job].
JsonMap cronjobView(CronJob job) => withoutNulls({
  'job_id': job.id,
  'name': job.name,
  'prompt': oneLine(job.prompt, 300),
  'schedule': job.schedule.toJson(),
  'state': job.state.name,
  'next_run_at': job.nextRunAt?.toIso8601String(),
  'last_run_at': job.lastRunAt?.toIso8601String(),
  'last_status': job.lastStatus,
  'last_error': job.lastError,
  'deliver': job.deliver == null ? 'local' : addressOf(job.deliver!),
  'repeat': job.repeatLimit,
  'runs': job.runCount,
  'skills': job.skills.isEmpty ? null : job.skills,
  'enabled_toolsets': job.toolsets,
});
