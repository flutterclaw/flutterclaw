import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../agent_look.dart';
import '../look/deeds.dart';
import '../look/machines.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';
import 'answering.dart';
import 'attempt.dart';

/// A request or a question of an agent, with everything needed to answer it. The
/// same in the chat, in the inbox and while talking.
///
/// In a chat it stays when it has been answered; [state] tells what became of it.
/// Lists of what is open show it without, and it leaves them by itself.
class AskCard extends ConsumerStatefulWidget {
  const AskCard(
    this.ask, {
    this.state = const AskOpen(),
    this.index = 1,
    this.count = 1,
    super.key,
  });

  final Ask ask;
  final AskState state;

  /// Of several that wait in the same place, which one this is, from 1.
  final int index;
  final int count;

  @override
  ConsumerState<AskCard> createState() => _AskCardState();
}

class _AskCardState extends ConsumerState<AskCard> {
  /// What the user chose. Stays until the machine says what became of the request,
  /// which is a moment after it has taken the answer.
  String? _sent;

  @override
  void didUpdateWidget(AskCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ask.id != widget.ask.id) _sent = null;
  }

  Future<void> _answer(
    String choice,
    Future<AskOutcome> Function() answer,
  ) async {
    if (_sent != null) return;
    if (!ref.read(answerGuardProvider).accepts(widget.ask.id)) return;
    setState(() => _sent = choice);
    const Answering(isSent: true).dispatch(context);
    final words = context.words;
    final arrived = await attempt(context, () async {
      if (await answer() == AskOutcome.tooLate && mounted) {
        showFcNotice(context, words.askTooLate);
        // It was not this answer. What became of the request comes by itself.
        setState(() => _sent = null);
      }
    });
    if (arrived || !mounted) return;
    setState(() => _sent = null);
    const Answering(isSent: false).dispatch(context);
  }

  @override
  Widget build(BuildContext context) {
    final ask = widget.ask;
    final machine = ref.watch(fleetProvider).find(ask.chat.machineId);
    // It was removed at this moment.
    if (machine == null) return const SizedBox.shrink();
    final agent = machine.agents.all
        .watch(context)
        .where((agent) => agent.id == ask.chat.agentId)
        .firstOrNull;
    final name = agent?.name ?? ask.chat.agentId;
    return AgentTint(
      hue: hueOf(
        context,
        ref,
        machineId: machine.id,
        agentId: ask.chat.agentId,
      ),
      child: switch (ask) {
        ApprovalAsk() => _approval(ask, machine, name, agent?.emoji),
        QuestionAsk() => _questions(ask, machine, name, agent?.emoji),
      },
    );
  }

  Widget _approval(
    ApprovalAsk ask,
    Machine machine,
    String agent,
    String? emoji,
  ) {
    final words = context.words;
    final deed = deedOfAsk(ask);
    final title = ask.goesOnInApp && deed != Deed.addService
        ? words.askNeedsYou(agent)
        : words.wants(agent, deed, tool: ask.toolName);
    if (widget.state case AskAnswered(:final choice, :final by, :final at)) {
      return FcReceipt(
        text: '${_settled(choice, by)} · ${_commandOf(ask) ?? title}',
        icon: choice == ApprovalChoice.deny ? FcIcon.close : FcIcon.check,
        tone: choice == ApprovalChoice.deny ? FcTone.neutral : FcTone.success,
        time: at == null ? null : When.of(context).time(at),
      );
    }
    void decide(ApprovalChoice choice) =>
        _answer(_idOf(choice), () => machine.decide(ask, choice));
    return FcApprovalCard(
      id: '${machine.id}/${ask.id}',
      title: title,
      preview: _preview(ask, deed),
      place: _placeOf(ask, machine),
      undo: switch (ask.canBeUndone) {
        true => FcUndo.possible,
        false => FcUndo.impossible,
        null when deed?.onlyLooks ?? false => null,
        null => FcUndo.unknown,
      },
      reason: switch ([?ask.explanation, ?ask.reason]) {
        [] => null,
        final said => words.revealed(said.join('\n')),
      },
      state: _state(machine),
      expiresAt: ask.expiresAt,
      index: widget.index,
      count: widget.count,
      emoji: emoji,
      onReconnect: machine.retry,
      allowLabel: switch (deed) {
        // Whether there is a page to open or not, this is what it does.
        Deed.addService => words.servicesConnect,
        _ when ask.goesOnInApp => words.askOpenPage,
        _ => null,
      },
      onAllow: () => decide(ApprovalChoice.once),
      onDeny: () => decide(ApprovalChoice.deny),
      options: [
        for (final choice in ask.choices)
          if (choice == ApprovalChoice.chat)
            FcApprovalOption(
              id: _idOf(choice),
              label: words.askForChat,
              covers: words.askCoversChat(_covers(ask)),
            )
          else if (choice == ApprovalChoice.always)
            FcApprovalOption(
              id: _idOf(choice),
              label: words.askAlways,
              covers: words.askCoversAlways(_covers(ask)),
              confirm: true,
            ),
      ],
      onOption: (id) => decide(ApprovalChoice.values.byName(id)),
    );
  }

  /// The beginning of a command, for the line that stays. Of everything else the
  /// title says what it was.
  String? _commandOf(ApprovalAsk ask) {
    final lines = ask.action.trim().split('\n');
    if (ask.subject != ApprovalSubject.command || lines.first.isEmpty) {
      return null;
    }
    final first = lines.first.characters;
    final isCut = lines.length > 1 || first.length > _commandLength;
    return context.words.revealed(
      '${first.take(_commandLength)}${isCut ? '…' : ''}',
    );
  }

  static const _commandLength = 80;

  /// What is allowed besides this one time.
  String _covers(ApprovalAsk ask) {
    final words = context.words;
    return switch (ask.alwaysCovers) {
      final covers? => words.revealed(covers),
      null => words.askCoversAnything,
    };
  }

  static String _idOf(ApprovalChoice choice) => switch (choice) {
    ApprovalChoice.once => FcDecision.allow,
    ApprovalChoice.deny => FcDecision.deny,
    _ => choice.name,
  };

  String? _placeOf(ApprovalAsk ask, Machine machine) {
    final words = context.words;
    if (ask.runsOn case final place?) {
      return place == 'sandbox'
          ? words.askRunsInSandbox
          : words.askRunsOn(words.revealed(place));
    }
    final machines = ref.watch(fleetProvider).machines.watch(context);
    return machines.length < 2
        ? null
        : words.askOn(machine.nameWithin(context));
  }

  /// What the agent wrote can try to deceive, so nothing in it stays hidden.
  FcPreview _preview(ApprovalAsk ask, Deed? deed) {
    final words = context.words;
    // Without the title to say the rest, only the whole text is complete.
    final details = ask.goesOnInApp || (deed?.saysAll ?? false)
        ? ask.content
        : null;
    final whole = words.revealed(ask.action);
    final path = switch (ask.path) {
      final path? when path != ask.action => words.revealed(path),
      _ => null,
    };
    final about = [?path, ?_siteOf(ask, details ?? ask.action)].join('\n');
    final title = about.isEmpty ? null : about;
    if (ask.diff case final diff?) {
      return FcChangePreview(
        words.revealed(diff, keepsGaps: true),
        title: path,
      );
    }
    if (ask.items.isNotEmpty) {
      return FcFactsPreview([
        for (final item in ask.items)
          (words.revealed(item.name), words.revealed(item.summary)),
      ], title: whole.isEmpty ? null : whole);
    }
    if (ask.recipients.isNotEmpty) {
      return FcMessagePreview(
        to: words.revealed(words.row(ask.recipients)),
        text: [?title, words.revealed(details ?? ask.action)].join('\n'),
      );
    }
    // The words of our own tools are written for people. What an unknown tool
    // is given is shown as it is.
    final isInWords =
        ask.goesOnInApp ||
        switch (ask.subject) {
          ApprovalSubject.phone ||
          ApprovalSubject.message ||
          ApprovalSubject.other => deed != null,
          _ => false,
        };
    if (isInWords) {
      return switch (details) {
        final details? when details.trim().isNotEmpty => FcTextPreview(
          words.revealed(details),
          title: title,
        ),
        _? when title != null => FcTextPreview(title),
        _ => FcTextPreview(whole, title: title),
      };
    }
    return FcCommandPreview(
      details == null || details.isEmpty ? whole : words.revealed(details),
      folder: title,
      language: deed == Deed.runCommand ? 'bash' : '',
    );
  }

  /// The site, unless [shown] names it already.
  String? _siteOf(ApprovalAsk ask, String shown) => switch (ask.site) {
    final site? when !shown.contains(site) => context.words.revealed(site),
    _ => null,
  };

  String _settled(ApprovalChoice? choice, String? by) {
    final words = context.words;
    if (choice == null) {
      return by == null ? words.askSettled : words.askSettledElsewhere;
    }
    final denied = choice == ApprovalChoice.deny;
    return switch (by) {
      null => switch (choice) {
        ApprovalChoice.once => words.askAllowed,
        ApprovalChoice.chat => words.askAllowedChat,
        ApprovalChoice.always => words.askAllowedAlways,
        ApprovalChoice.deny => words.askDenied,
      },
      '' => denied ? words.askDeniedElsewhere : words.askAllowedElsewhere,
      final who =>
        denied
            ? words.askDeniedBy(words.revealed(who))
            : words.askAllowedBy(words.revealed(who)),
    };
  }

  FcDecision _state(Machine machine) {
    final words = context.words;
    final isUp = machine.link.watch(context).isUp;
    return switch (widget.state) {
      AskOver(:final wasWithdrawn) => FcDecision.expired(
        wasWithdrawn ? words.askWithdrawn : words.askExpired,
      ),
      AskAnswered() => FcDecision.answered(words.askSettledElsewhere),
      AskAnswering(:final choice) => FcDecision.sending(
        _sent ?? (choice == null ? FcDecision.allow : _idOf(choice)),
      ),
      AskOpen() when _sent != null => FcDecision.sending(_sent!),
      AskOpen() when !isUp => FcDecision.offline(
        words.askOffline(machine.nameIn(context)),
      ),
      AskOpen() => const FcDecision.waiting(),
    };
  }

  Widget _questions(
    QuestionAsk ask,
    Machine machine,
    String agent,
    String? emoji,
  ) {
    final words = context.words;
    final (state, answers) = switch (widget.state) {
      AskAnswered(:final answers, :final by, :final at) => (
        FcDecision.answered(switch (by) {
          // Only an answer that was given here has a time without a name.
          null when answers == null =>
            at == null ? words.askSettledQuestion : words.askSkipped,
          null => words.askYourAnswer,
          '' => words.askSettledElsewhere,
          final who => words.askAnsweredBy(words.revealed(who)),
        }, positive: answers != null),
        {
          for (final question in ask.questions)
            question.id: _said(question, answers?[question.id] ?? const []),
        },
      ),
      _ => (
        _state(machine),
        {
          for (final question in ask.questions)
            if (ask.given[question.id] case final values?)
              question.id: _said(question, values),
        },
      ),
    };
    return FcQuestionCard(
      id: '${machine.id}/${ask.id}',
      title: ask.questions.length == 1
          ? null
          : words.askQuestions(agent, ask.questions.length),
      questions: [
        for (final question in ask.questions)
          FcQuestion(
            id: question.id,
            text: words.revealed(question.text),
            multiple: question.allowsSeveral,
            allowsOther: question.allowsOther,
            secret: question.isSecret,
            options: [
              for (final choice in question.choices)
                FcQuestionOption(
                  id: choice.value,
                  label: words.revealed(choice.value),
                  detail: _detailOf(choice),
                ),
            ],
          ),
      ],
      state: state,
      answers: answers,
      expiresAt: ask.expiresAt,
      index: widget.index,
      count: widget.count,
      emoji: emoji,
      onReconnect: machine.retry,
      onAnswer: (answers) => _answer(
        FcDecision.allow,
        () => machine.answer(ask, {
          for (final MapEntry(key: id, value: answer) in answers.entries)
            id: [
              ...answer.options,
              if (answer.text case final text? when text.trim().isNotEmpty)
                text,
            ],
        }),
      ),
      onSkip: () => _answer(FcDecision.deny, () => machine.answer(ask, null)),
      onInput: () => machine.answering(ask),
    );
  }

  String? _detailOf(QuestionChoice choice) {
    final parts = [
      if (choice.isRecommended) context.words.askRecommended,
      if (choice.detail case final detail? when detail.trim().isNotEmpty)
        context.words.revealed(detail),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static FcAnswer _said(Question question, List<String> values) {
    final offered = {for (final choice in question.choices) choice.value};
    final own = values.where((value) => !offered.contains(value));
    return FcAnswer(
      options: values.where(offered.contains).toSet(),
      text: own.isEmpty ? null : own.join(', '),
    );
  }
}
