import 'package:fc_core/fc_core.dart';

import '../../api/host.dart';
import '../../api/principal.dart';
import '../../api/prompt.dart' show DeliveryTarget;
import '../../store/codec.dart' show principalFromJson, principalToJson;

/// A command that runs on after the call that started it.
final class BackgroundJob {
  const BackgroundJob({
    required this.id,
    required this.agentId,
    required this.sessionId,
    required this.command,
    required this.startedAt,
    this.takesInput = false,
    this.wasToldToFetch = false,
    this.notice,
  });

  final String id;
  final String agentId;
  final String? sessionId;
  final String command;
  final DateTime startedAt;

  /// Whether [BackgroundJobs.type] reaches it.
  final bool takesInput;

  /// Whether something it was sent makes it print text of others.
  final bool wasToldToFetch;

  /// Who hears of its end, until they have.
  final JobNotice? notice;

  ShellOwner get owner => ShellOwner.agent(agentId);

  JsonMap toJson() => withoutNulls({
    'agent': agentId,
    'session': sessionId,
    'command': command,
    'started_at': startedAt.toIso8601String(),
    'input': takesInput ? true : null,
    'fetches': wasToldToFetch ? true : null,
    'notice': notice?.toJson(),
  });

  BackgroundJob _with({bool? wasToldToFetch, JobNotice? notice}) =>
      BackgroundJob(
        id: id,
        agentId: agentId,
        sessionId: sessionId,
        command: command,
        startedAt: startedAt,
        takesInput: takesInput,
        wasToldToFetch: wasToldToFetch ?? this.wasToldToFetch,
        notice: notice,
      );

  BackgroundJob get fetching => _with(wasToldToFetch: true, notice: notice);
  BackgroundJob get withoutNotice => _with();

  static BackgroundJob? fromJson(String id, JsonMap json) {
    final startedAt = DateTime.tryParse(json.str('started_at') ?? '');
    return startedAt == null
        ? null
        : BackgroundJob(
            id: id,
            agentId: json.str('agent') ?? '',
            sessionId: json.str('session'),
            command: json.str('command') ?? '',
            startedAt: startedAt,
            takesInput: json.flag('input'),
            wasToldToFetch: json.flag('fetches'),
            notice: switch (json.object('notice')) {
              null => null,
              final notice => JobNotice.fromJson(notice),
            },
          );
  }
}

/// The turn that started a job and wants to hear of its end, which comes back in
/// its name and with its answer at the same place.
final class JobNotice {
  const JobNotice({required this.by, this.deliver});

  final Principal by;
  final DeliveryTarget? deliver;

  JsonMap toJson() =>
      withoutNulls({'by': principalToJson(by), 'deliver': deliver?.toJson()});

  static JobNotice? fromJson(JsonMap json) => switch (json.object('by')) {
    null => null,
    final by => JobNotice(
      by: principalFromJson(by),
      deliver: switch (json.object('deliver')) {
        null => null,
        final deliver => DeliveryTarget.fromJson(deliver),
      },
    ),
  };
}

/// State of a job at one moment.
final class JobReport {
  const JobReport({
    required this.state,
    required this.output,
    required this.size,
    this.exitCode,
  });

  /// `running`, `exited`, or `lost` when the sandbox was stopped under it.
  final String state;
  final int? exitCode;

  /// The part of the log that was asked for.
  final List<int> output;

  /// Size of the whole log in bytes.
  final int size;
}
