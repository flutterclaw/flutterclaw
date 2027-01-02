import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../encode/names.dart';

/// Parts of a Hermes job the phone does not run.
const List<String> _unsupported = [
  'script',
  'monitor_script',
  'monitor_url',
  'context_from',
  'workdir',
  'base_url',
  'interpreter',
  'no_agent',
  'attach_to_session',
  'catch_up',
  'grace_minutes',
  'jitter_seconds',
  'wrap_response',
  'failure_deliver',
];

/// 29 February, a minute before midnight.
const String _byHand = '59 23 29 2 *';

/// Everything a client may set on a job.
const Set<String> cronFields = {
  'name',
  'prompt',
  'schedule',
  // Ours: a job that waits for something instead of a time.
  'trigger',
  'deliver',
  'repeat',
  'skills',
  'skill',
  'model',
  'provider',
  'reasoning_effort',
  'enabled_toolsets',
  'timezone',
  'enabled',
  'state',
  'paused',
  'paused_reason',
};

/// Reads what clients send to create or change a job. Both the REST routes and
/// `cron.manage` use it.
final class CronInput {
  CronInput(this.runtime, this.values, {required this.now}) {
    for (final MapEntry(:key, :value) in values.entries) {
      if (_isEmpty(value)) continue;
      if (_unsupported.contains(key)) {
        throw _refused(key, 'The phone cannot run jobs with "$key".');
      }
      if (!cronFields.contains(key)) {
        throw _refused(key, 'A job has no field "$key".');
      }
    }
  }

  final ClawRuntime runtime;
  final JsonMap values;
  final DateTime now;

  static bool _isEmpty(Object? value) =>
      value == null ||
      value == false ||
      value == '' ||
      (value is List<Object?> && value.isEmpty);

  bool has(String key) => values[key] != null;

  String? text(String key) => switch (values[key]) {
    null => null,
    final String value => value,
    _ => throw _refused(key, '$key must be text.'),
  };

  CronSchedule? get schedule => _scheduleIn(_zone);

  /// Null both when absent and for that of the phone.
  String? get _zone => switch (text('timezone')?.trim()) {
    null || '' => null,
    final zone => zone,
  };

  CronSchedule? _scheduleIn(String? zone) {
    if (values['trigger'] case final Object given) {
      final json = asJsonMap(given);
      final trigger = json == null ? null : CronTrigger.tryParse(json);
      return trigger == null
          ? throw _refused('trigger', 'The phone does not know this trigger.')
          : RunWhen(trigger);
    }
    final written = text('schedule')?.trim();
    if (written == null) return null;
    // What clients store on servers that know no job without a time.
    if (written == _byHand) return const RunByHand();
    return parseScheduleText(
      written,
      now: now,
      timeZone: zone,
      phoneZone: runtime.host.status.timeZone,
    );
  }

  /// Null both when absent and for `local`. The name of a messenger alone means
  /// the private chat of the owner there, the home chat of Hermes.
  DeliveryTarget? get deliver {
    final written = text('deliver')?.trim() ?? '';
    // `origin` is the chat a job was made in, which a client on another machine
    // does not have.
    if (written.isEmpty || written == 'local' || written == 'origin') {
      return null;
    }
    if (written.contains(',')) {
      throw _refused(
        'deliver',
        runtime.say('A routine can send its result to one messenger only.'),
      );
    }
    final parts = written.split(':');
    final channel = (runtime.channels?.channels ?? const <ChannelView>[])
        .where((view) => view.id == parts.first && view.isConfigured)
        .firstOrNull;
    if (channel != null && parts.length == 1) {
      return runtime.deliveries.ownersChat(channel.id) ??
          (throw _refused(
            'deliver',
            runtime.say(
              'You have no direct chat with the agent in {messenger} yet. '
              'Write to it there first.',
              {'messenger': channel.name},
            ),
          ));
    }
    if (channel == null || parts.length > 3 || parts[1].isEmpty) {
      throw _refused(
        'deliver',
        runtime.say(
          'Send results to {here}, to the name of a connected messenger, or '
          'to {there}.',
          {'here': 'local', 'there': 'channel:chat'},
        ),
      );
    }
    return DeliveryTarget(
      channel: parts[0],
      chatId: parts[1],
      threadId: parts.length > 2 ? parts[2] : null,
    );
  }

  /// Null both when absent and for "as often as it comes".
  int? get repeat => switch (values['repeat']) {
    null => null,
    final int times when times > 0 => times,
    int() => null,
    'forever' => null,
    _ => throw _refused('repeat', 'repeat must be a whole number.'),
  };

  List<String>? _texts(String key) => switch (values[key]) {
    null => null,
    final List<Object?> items when items.every((item) => item is String) =>
      items.cast<String>(),
    _ => throw _refused(key, '$key must be a list of texts.'),
  };

  List<String>? get skills =>
      _texts('skills') ??
      switch (text('skill')) {
        null || '' => null,
        final skill => [skill],
      };

  List<String>? get toolsets => _texts('enabled_toolsets');

  ModelRef? get model {
    final name = text('model')?.trim() ?? '';
    final provider = text('provider')?.trim() ?? '';
    if (name.isEmpty) {
      if (provider.isNotEmpty) {
        throw _refused('provider', 'Name the model of this provider too.');
      }
      return null;
    }
    return modelNamed(
          runtime,
          name,
          provider: provider.isEmpty ? null : provider,
        ) ??
        (throw _refused('model', 'No provider is set up for this model.'));
  }

  ReasoningEffort? get effort {
    final name = text('reasoning_effort')?.trim() ?? '';
    if (name.isEmpty) return null;
    return effortNamed(name) ??
        (throw _refused('reasoning_effort', 'Unknown reasoning effort.'));
  }

  CronDraft draft(String agentId) {
    final prompt = text('prompt')?.trim() ?? '';
    if (prompt.isEmpty) throw _refused('prompt', 'A job needs a task.');
    final when = schedule;
    if (when == null) throw _refused('schedule', 'A job needs a schedule.');
    final name = text('name')?.trim() ?? '';
    return CronDraft(
      agentId: agentId,
      prompt: prompt,
      schedule: when,
      name: name.isEmpty ? null : name,
      deliver: deliver,
      model: model,
      effort: effort,
      toolsets: toolsets,
      skills: skills ?? const [],
      repeatLimit: repeat,
    );
  }

  /// The new schedule of [job], or null when it stays as it is. The zone is a
  /// field of its own in Hermes: clients that do not know it send only a new
  /// time, which is one in the zone the job has.
  CronSchedule? _newSchedule(CronJob job, String shown) {
    final present = job.schedule;
    final zone = values.containsKey('timezone')
        ? _zone
        : present is RunOnCron
        ? present.timeZone
        : null;
    final written = text('schedule')?.trim();
    if (has('trigger') || written != null && written != shown) {
      return _scheduleIn(zone);
    }
    return present is RunOnCron
        ? RunOnCron(present.expression, timeZone: zone)
        : null;
  }

  /// [job] with the fields that are present changed. A schedule sent back in
  /// the words it was shown in stays as it is.
  CronJob change(CronJob job, {required String shownSchedule}) {
    final enabled = switch (values['enabled']) {
      null => null,
      final bool value => value,
      _ => throw _refused('enabled', 'enabled must be true or false.'),
    };
    return job.copyWith(
      name: text('name'),
      prompt: text('prompt'),
      schedule: _newSchedule(job, shownSchedule),
      state: switch (enabled) {
        null => null,
        true => CronJobState.active,
        false => CronJobState.paused,
      },
      deliver: has('deliver') ? deliver : job.deliver,
      model: has('model') ? model : job.model,
      effort: has('reasoning_effort') ? effort : job.effort,
      toolsets: has('enabled_toolsets') ? toolsets : job.toolsets,
      skills: skills,
      repeatLimit: has('repeat') ? repeat : job.repeatLimit,
    );
  }
}

RuntimeRefusal _refused(String key, String detail) => RuntimeRefusal(
  RefusalReason.invalidParams,
  field: key,
  fields: [key],
  detail: detail,
);

/// The job a client means: by id, or by a name only one job has.
CronJob? cronJobNamed(ClawRuntime runtime, String reference) {
  final byId = runtime.cron.find(reference);
  if (byId != null) return byId;
  final named = [
    for (final job in runtime.cron.jobs())
      if (job.name == reference) job,
  ];
  return named.length == 1 ? named.single : null;
}
