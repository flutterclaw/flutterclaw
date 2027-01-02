import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/tool_names.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/browse_link.dart';
import '../../../app/parts/loaded.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import '../groups.dart';
import '../may/refused_banner.dart';
import '../may/refused_sites.dart';
import '../may/run_banner.dart';
import '../support.dart';
import 'last_runs.dart';
import 'run_report.dart';
import 'unsent_result.dart';

/// What the last run brought: the answer to read, when that was, and the way
/// into its chat.
class ResultSection extends StatelessWidget {
  const ResultSection({
    required this.machine,
    required this.routine,
    required this.runs,
    required this.onEdit,
    super.key,
  });

  final Machine machine;
  final Routine routine;
  final LastRuns runs;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => Loaded<LatestRun?>(
    load: () async {
      try {
        return await runs.latest(machine, routine);
      } on Trouble {
        // The history below says so, with a button to try again.
        return null;
      }
    },
    about: runs.about(routine),
    waiting: const FcSkeleton.rows(2),
    builder: (context, latest, _) =>
        latest == null ? const SizedBox.shrink() : _result(context, latest),
  );

  Widget _result(BuildContext context, LatestRun latest) {
    final LatestRun(:run, :report) = latest;
    final words = context.words;
    final chat = run.chat;
    final failed = run.result == RoutineResult.failed;
    final answer = report.isSilent
        ? null
        : switch (report.answer?.text ?? _spoken(run.summary)) {
            final text? => withoutFailureSign(text).trim(),
            null => null,
          };
    final isUnsent = run.result == RoutineResult.notSent;
    final delivery = report.isSilent ? null : report.answer?.delivery;
    final canEdit = changesRoutines(machine) && routine.canEdit;
    // The card above says why there is none.
    final hasResult = answer != null || !failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (report.refused.isNotEmpty)
          RefusedBanner(
            machine: machine,
            routine: routine,
            refused: report.refused,
            onEdit: onEdit,
          ),
        if (report.refusedSites.isNotEmpty)
          RefusedSites(
            machine: machine,
            routine: routine,
            sites: report.refusedSites,
            onEdit: canEdit ? onEdit : null,
          ),
        if (report.strayed.difference({_mail}) case final others
            when others.isNotEmpty)
          RunBanner(
            text: words.routinesStrayed(_namesOf(others, words)),
            action: words.routinesEditTitle,
            onAction: canEdit ? onEdit : null,
          ),
        if (report.strayed.contains(_mail))
          RunBanner(
            text: words.routinesTaintedMail,
            action: words.routinesEditTitle,
            onAction: canEdit ? onEdit : null,
          ),
        if (report.tainted.isNotEmpty)
          RunBanner(
            text: words.routinesTainted(_namesOf(report.tainted, words)),
            action: words.routinesEditTitle,
            onAction: canEdit ? onEdit : null,
          ),
        if (hasResult || chat != null)
          FcSection(
            header: words.routinesResult,
            children: [
              if (isUnsent || delivery != null)
                UnsentResult(
                  RoutineEntry(machine, routine),
                  delivery: delivery,
                  onEdit: onEdit,
                ),
              if (hasResult)
                FcRowSurface(
                  child: _Answer(
                    key: ValueKey(run.id),
                    at: run.startedAt,
                    text: answer,
                    instead: run.result == RoutineResult.skipped
                        ? readableError(run.error) ?? words.routinesMissedMore
                        : run.result == RoutineResult.stopped
                        ? words.routinesStoppedMore
                        : report.isSilent || run.summary?.trim() == ''
                        ? words.routinesResultSilent
                        : words.routinesResultNone,
                  ),
                ),
              if (chat != null)
                FcRow(
                  icon: FcIcon.message,
                  title: words.routinesOpenChat,
                  disclosure: true,
                  onTap: () => context.open(ChatSpot(chat)),
                ),
            ],
          ),
      ],
    );
  }

  /// The tool for email, whose sending is a sentence of its own.
  static const String _mail = 'email';

  static String _namesOf(Set<String> tools, Words words) =>
      words.row([for (final tool in tools) words.nameOfToolInRoutine(tool)]);

  static String? _spoken(String? summary) {
    final text = summary?.trim() ?? '';
    return text.isEmpty || RunReport.isSilence(text) ? null : text;
  }
}

/// The text of an answer, folded when it is long.
class _Answer extends ConsumerStatefulWidget {
  const _Answer({
    required this.at,
    required this.text,
    required this.instead,
    super.key,
  });

  final DateTime? at;
  final String? text;

  /// Said when there is no [text].
  final String instead;

  @override
  ConsumerState<_Answer> createState() => _AnswerState();
}

class _AnswerState extends ConsumerState<_Answer> {
  /// About what fits half a screen.
  static const int _most = 700;
  bool _isOpen = false;

  /// Up to the end of a paragraph, or of a word.
  static String _beginning(String text) {
    final cut = text.substring(0, _most);
    final paragraph = cut.lastIndexOf('\n\n');
    if (paragraph > _most ~/ 3) return cut.substring(0, paragraph);
    final word = cut.lastIndexOf(RegExp(r'\s'));
    return '${cut.substring(0, word > 0 ? word : _most - 2)}…';
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final text = widget.text;
    final isLong = text != null && text.length > _most + _most ~/ 4;
    final quiet = context.type.callout.copyWith(
      color: context.colors.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: FcSpace.x2,
      children: [
        if (widget.at case final at?)
          WholeWords(When.of(context).full(at), style: quiet),
        if (text == null)
          WholeWords(widget.instead, style: context.type.body)
        else
          SoftSize(
            child: FcMarkdown(
              text: isLong && !_isOpen ? _beginning(text) : text,
              onLink: (address) => browseLink(context, ref, address),
            ),
          ),
        if (isLong)
          FcButton(
            label: _isOpen ? words.routinesShowLess : words.routinesShowFull,
            kind: FcButtonKind.plain,
            size: FcButtonSize.small,
            onPressed: () => setState(() => _isOpen = !_isOpen),
          ),
      ],
    );
  }
}
