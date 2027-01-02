import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_runtime/fc_runtime.dart' show SilenceRule, readSilence;

/// What the chat of a run tells about it.
final class RunReport {
  const RunReport({
    this.answer,
    this.failure,
    this.refused = const {},
    this.refusedSites = const {},
    this.strayed = const {},
    this.tainted = const {},
    this.isRead = true,
  });

  factory RunReport.of(Timeline timeline) => RunReport(
    answer: timeline.items
        .whereType<AgentReply>()
        .where((reply) => reply.text.trim().isNotEmpty)
        .lastOrNull,
    failure: switch (timeline.items.lastOrNull) {
      final ChatFailure failure => failure,
      _ => null,
    },
    refused: {for (final said in _results(timeline)) ?refusedToolIn(said)},
    refusedSites: {
      for (final said in _results(timeline)) ...refusedSitesIn(said),
    },
    strayed: {for (final said in _results(timeline)) ?strayedToolIn(said)},
    tainted: {for (final said in _results(timeline)) ?taintedToolIn(said)},
  );

  static Iterable<String> _results(Timeline timeline) => [
    for (final work in timeline.items.whereType<Work>())
      for (final step in work.entries.whereType<ToolStep>()) ...[
        ?step.output,
        ?step.message,
        ?step.summary,
      ],
  ];

  /// The last thing the agent said.
  final AgentReply? answer;

  /// Why it ended, when nothing came after that.
  final ChatFailure? failure;

  /// The tools it wanted to use and that nobody was there to allow.
  final Set<String> refused;

  /// Where it wanted to open addresses that it had put together itself, or to
  /// send something to one that nobody had given it.
  final Set<String> refusedSites;

  /// The tools with which it wanted to reach somebody or something that its task
  /// does not name, after it had read text of others.
  final Set<String> strayed;

  /// The tools that no routine uses any more after that.
  final Set<String> tainted;

  /// False when the chat could not be read.
  final bool isRead;

  /// Whether the agent had nothing to tell. Nobody got this answer.
  bool get isSilent => isSilence(answer?.text ?? '');

  static bool isSilence(String answer) =>
      readSilence(answer, SilenceRule.unattended).isSilent;

  /// Whether the agent itself said that it did not get the task done.
  bool get saidItFailed => saysItFailed(answer?.text ?? '');
}

/// The words of `ToolPolicy` in fc_runtime. They count only where a result
/// begins with them: a page or a mail may say the same, to have the user allow
/// something.
final RegExp _refusal = RegExp(
  r'^Nobody is here to allow (\S+)\. The user can allow it for this routine',
);

/// The tool that [output] says a routine was not allowed to use. Null for every
/// other output, also for what no permission would change.
String? refusedToolIn(String output) => _refusal.firstMatch(output)?[1];

/// The words of `OwnRequestRule` in fc_runtime, at the beginning as well.
final RegExp _siteRefusal = RegExp(
  r'^Nobody is here to allow an address at (\S+(?:, \S+)*) that you have put '
  'together',
);

/// Those of `RoutineRecipients.refusalOf`, when allowing a site is enough.
final RegExp _strayedToSite = RegExp(
  r'^Nobody is here to let \S+ reach somebody new at (\S+)\. ',
);

/// The sites that [output] says a routine was not allowed to send something to.
List<String> refusedSitesIn(String output) => [
  ...?_siteRefusal.firstMatch(output)?[1]?.split(', '),
  ?_strayedToSite.firstMatch(output)?[1],
];

/// The words of `RoutineRecipients.refusalOf` in fc_runtime, at the beginning as
/// well.
final RegExp _strayed = RegExp(
  r'^Nobody is here to let (\S+) reach somebody new\. ',
);
final RegExp _tainted = RegExp(
  r'^Nobody is here to look at (\S+) after text from others\. ',
);

/// The tool that [output] says a routine did not use, because whom or what it
/// would have reached is not in its task. Null for a site, of which
/// [refusedSitesIn] knows.
String? strayedToolIn(String output) => _strayed.firstMatch(output)?[1];

/// The tool that [output] says a routine did not use, because it had read text of
/// others before.
String? taintedToolIn(String output) => _tainted.firstMatch(output)?[1];

/// Reads [chat] once, as the machine has it now.
Future<RunReport> readRun(Machine machine, ChatRef chat) async {
  final handle = machine.openChat(chat.agentId, chat.chatId);
  bool isThere(Timeline timeline) => switch (timeline.state) {
    TimelineState.loading || TimelineState.remembered => false,
    TimelineState.current || TimelineState.failed || TimelineState.gone => true,
  };
  try {
    var timeline = handle.timeline.value;
    if (!isThere(timeline)) {
      timeline = await handle.timeline.changes
          .firstWhere(isThere, orElse: () => handle.timeline.value)
          .timeout(
            const Duration(seconds: 15),
            // What was seen before is better than nothing.
            onTimeout: () => handle.timeline.value,
          );
    }
    return timeline.items.isEmpty && timeline.state != TimelineState.current
        ? const RunReport(isRead: false)
        : RunReport.of(timeline);
  } finally {
    handle.close();
  }
}

typedef RefusedLately = ({Set<String> tools, Set<String> sites});

/// The tools and sites that were refused in the last runs of [routine].
///
/// Empty when that cannot be read: it only saves the user from searching.
Future<RefusedLately> refusedLately(
  Machine machine,
  Routine routine, {
  int runs = 3,
}) async {
  try {
    final last = await machine.routines!.runs(routine, limit: runs);
    final reports = await Future.wait([
      for (final run in last)
        if (run.chat case final chat?) readRun(machine, chat),
    ]);
    return (
      tools: {for (final report in reports) ...report.refused},
      sites: {for (final report in reports) ...report.refusedSites},
    );
  } on Trouble {
    return (tools: const <String>{}, sites: const <String>{});
  }
}
