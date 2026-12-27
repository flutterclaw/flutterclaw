import '../../kernel/zones.dart';

/// Facts for the model that go with the prompt of a run.
String cronContext({
  required String jobName,
  required DateTime now,
  required DateTime scheduledFor,
  required bool isDelivered,
  required bool isManual,
  required List<String> missingSkills,
  String? timeZone,
}) {
  final zone = zoneOrUtc(timeZone);
  String shown(DateTime at) =>
      '${wallClock(at, zone).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} ${zone.name}';
  final isLate = now.difference(scheduledFor) > const Duration(minutes: 30);
  return [
    '[This is a run of the scheduled job "$jobName". Nobody is watching, so do '
        'not ask questions: decide and say what you assumed.',
    if (isDelivered)
      'Your final reply is sent to the user as a message. Do not use '
          'send_message for it.'
    else
      'Your final reply is shown to the user in the app.',
    'If there is nothing worth telling, reply with exactly [SILENT] and '
        'nothing else. If the task failed, start the reply with '
        '[CRON_FAILURE] and say why.',
    'Words like "every day" in the task describe this job. Do not create or '
        'change jobs because of them.',
    'Time of this run: ${shown(now)}.',
    if (isLate && !isManual)
      'It was due at ${shown(scheduledFor)} and is late, because the phone was '
          'off, asleep or almost empty. Runs in between were left out. Take care that the '
          'answer makes sense now.',
    if (missingSkills.isNotEmpty)
      'These skills of the job do not exist any more: '
          '${missingSkills.join(', ')}. Mention it in one line.',
  ].join('\n').replaceFirst(RegExp(r'$'), ']');
}
