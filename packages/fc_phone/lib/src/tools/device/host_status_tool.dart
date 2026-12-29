import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// How this phone does as the server of its agents. The app tells it, because
/// an agent that sleeps does not know that it did.
final class HostReport {
  const HostReport({
    required this.answers,
    this.runningSince,
    this.startedBy,
    this.gone,
    this.ended,
    this.isHeldBack,
    this.lastWokenAt,
    this.power = const [],
    this.messengers = const [],
    this.accounts = const [],
    this.problems = const [],
    this.reach,
    this.connectedApps = 0,
  });

  /// When people get an answer: "always", "only while the app is open".
  final String answers;

  /// Since when the phone has been running as a server without a break, and what
  /// started it.
  final DateTime? runningSince;
  final String? startedBy;

  /// When it was missing last, and why.
  final HostGap? gone;

  /// When the system ended the app last, and why.
  final ({DateTime at, String reason})? ended;

  /// Whether the system slows the app down to save battery. Null when nobody
  /// knows.
  final bool? isHeldBack;

  /// When the phone last woke up to look after its connections.
  final DateTime? lastWokenAt;

  /// What makes the agents hold back, in sentences.
  final List<String> power;
  final List<HostMessenger> messengers;

  /// Companies with models that work, and what is wrong with the others.
  final List<({String name, String? problem})> accounts;

  /// Everything else that is wrong, in sentences.
  final List<String> problems;

  /// Who can connect: "this phone only", "the local network".
  final String? reach;
  final int connectedApps;
}

/// A time without connection. Without [to] it still goes on.
typedef HostGap = ({DateTime from, DateTime? to, String? reason});

final class HostMessenger {
  const HostMessenger({
    required this.name,
    required this.state,
    this.problem,
    this.lastMessageAt,
    this.gaps = const [],
  });

  final String name;
  final String state;
  final String? problem;
  final DateTime? lastMessageAt;

  /// In the last day.
  final List<HostGap> gaps;
}

/// Lets an agent answer "why did you not answer last night?". Only for the
/// agents of this phone and only for its owner: it says when the phone is off.
final class HostStatusTool extends PhoneTool {
  const HostStatusTool(this._report);

  final Future<HostReport> Function() _report;

  /// So many tell what a night was like.
  static const int _mostGaps = 12;

  @override
  HostTool offer(Phone phone) => HostTool(
    descriptor: ToolDescriptor(
      name: 'host_status',
      toolset: 'phone',
      isParallelSafe: true,
      description:
          'How the phone you run on does as your server: since when it runs, '
          'when and why it was off, whether messengers were connected, '
          'problems with AI accounts and battery saving. Use it when the '
          'owner asks why you did not answer or were late.',
      parameters: schema({}),
    ),
    isOwnerOnly: true,
  );

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final report = await request.wait(_report());
    String at(DateTime instant) => request.zone.text(instant);
    Map<String, Object?> gap(HostGap gap) => {
      'from': at(gap.from),
      if (gap.to case final to?) 'to': at(to) else 'still_going_on': true,
      'reason': ?gap.reason,
    };
    return answer({
      'now': at(request.clock.now()),
      'answers': report.answers,
      if (report.runningSince case final since?) 'running_since': at(since),
      'started_by': ?report.startedBy,
      if (report.gone case final gone?) 'last_time_off': gap(gone),
      if (report.ended case final ended?)
        'last_ended_by_system': {'at': at(ended.at), 'reason': ended.reason},
      'slowed_down_by_battery_saving': ?report.isHeldBack,
      if (report.lastWokenAt case final woken?)
        'last_looked_after_connections': at(woken),
      if (report.power.isNotEmpty) 'power': report.power,
      'messengers': [
        for (final messenger in report.messengers)
          {
            'name': messenger.name,
            'state': messenger.state,
            'problem': ?messenger.problem,
            if (messenger.lastMessageAt case final last?)
              'last_message': at(last),
            if (messenger.gaps.isNotEmpty) ...{
              'interruptions_last_day': messenger.gaps.length,
              'latest_interruptions': [
                for (final each in messenger.gaps.reversed.take(_mostGaps))
                  gap(each),
              ],
            },
          },
      ],
      'accounts': [
        for (final (:name, :problem) in report.accounts)
          {'name': name, 'problem': ?problem},
      ],
      'reachable_from': ?report.reach,
      'connected_apps': report.connectedApps,
      if (report.problems.isNotEmpty) 'problems': report.problems,
      'note':
          'Interruptions are only known since the app was started last. '
          'Without a cause here, look at the chats and routines of that time.',
    });
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final say = request.say;
    return card(
      say,
      say('Check this phone as a server'),
      explanation: say(
        'It sees when the phone was off, and how messengers and accounts are.',
      ),
      always: (scope: 'read', label: say('checking this phone as a server')),
    );
  }
}
