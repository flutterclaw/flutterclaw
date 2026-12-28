import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../words/words.dart';
import 'report_sheet.dart';

/// Answers, and a way to report a problem.
class HelpPage extends StatefulWidget {
  const HelpPage({super.key});

  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  /// The question whose answer is open.
  int? _open;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final questions = [
      (
        words.settingsHelpAnswerQ,
        words.settingsHelpAnswerA,
        words.settingsHelpAnswerDo,
        const AccountsSpot() as Spot,
      ),
      (
        words.settingsHelpComputerQ,
        words.settingsHelpComputerA,
        words.settingsHelpComputerDo,
        const ConnectionsSpot(),
      ),
      (
        words.settingsHelpNoticeQ,
        context.fc.isApple
            ? words.settingsHelpNoticeApple
            : words.settingsHelpNoticeAndroid,
        words.settingsHelpNoticeDo,
        const NotificationsSpot(),
      ),
      (
        words.settingsHelpSeeQ,
        words.settingsHelpSeeA,
        words.settingsHelpSeeDo,
        const LendingSpot(),
      ),
      (
        words.settingsHelpCostQ,
        words.settingsHelpCostA,
        words.settingsHelpCostDo,
        const UsageSpot(),
      ),
    ];
    return FcPage(
      title: words.settingsHelp,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsHelpQuestions,
            children: [
              for (final (index, (question, answer, action, spot))
                  in questions.indexed)
                _Question(
                  question: question,
                  answer: answer,
                  action: action,
                  isOpen: _open == index,
                  onTap: () =>
                      setState(() => _open = _open == index ? null : index),
                  onAction: () => context.open(spot),
                ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.settingsHelpMore,
            children: [
              FcRow(
                icon: FcIcon.report,
                title: words.settingsHelpReport,
                onTap: () => unawaited(showReportSheet(context)),
              ),
              FcRow(
                icon: FcIcon.history,
                title: words.settingsHelpLog,
                selected: context.showsBeside(const LogSpot()),
                onTap: () => context.open(const LogSpot()),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

/// A question that opens its answer in place.
class _Question extends StatelessWidget {
  const _Question({
    required this.question,
    required this.answer,
    required this.action,
    required this.isOpen,
    required this.onTap,
    required this.onAction,
  });

  final String question;
  final String answer;
  final String action;
  final bool isOpen;
  final VoidCallback onTap;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final title = WholeWords(question, style: context.type.headline);
    final mark = FcIconView(
      isOpen ? FcIcon.up : FcIcon.down,
      size: symbolSize(context, FcSpace.x5),
      color: context.colors.textSecondary,
    );
    return FcRowSurface(
      padding: EdgeInsets.zero,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: isOpen,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: context.fc.target),
              child: Padding(
                padding: const EdgeInsets.all(FcSpace.x4),
                child: hasHugeText(context)
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [title, mark],
                      )
                    : Row(
                        spacing: FcSpace.x3,
                        children: [
                          Expanded(child: title),
                          mark,
                        ],
                      ),
              ),
            ),
          ),
          SoftSize(
            child: isOpen
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                      FcSpace.x4,
                      0,
                      FcSpace.x4,
                      FcSpace.x4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: FcSpace.x3,
                      children: [
                        WholeWords(
                          answer,
                          style: context.type.callout.copyWith(
                            color: context.colors.textSecondary,
                          ),
                        ),
                        FcButton(
                          label: action,
                          kind: FcButtonKind.secondary,
                          size: FcButtonSize.small,
                          onPressed: onAction,
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}
