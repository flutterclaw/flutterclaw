import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../words/words.dart';
import '../lines/chat_line.dart';
import '../lines/remedy.dart';
import 'chat_scope.dart';

/// Why there is no answer, what is safe, and the one thing that helps.
class FailureView extends ConsumerStatefulWidget {
  const FailureView(this.line, {super.key});

  final FailureLine line;

  @override
  ConsumerState<FailureView> createState() => _FailureViewState();
}

class _FailureViewState extends ConsumerState<FailureView> {
  @override
  Widget build(BuildContext context) {
    final ChatScope(:acts, :info, :agent) = ChatScope.of(context);
    final words = context.words;
    final failure = widget.line.failure;
    final isPhone = acts.machine.kind == MachineKind.phone;
    // After a start they are known later than the chat.
    if (isPhone) ref.watch(thisPhoneProvider).accounts.all.watch(context);
    final (title, usual) = _said(words, agent.name, failure, isPhone: isPhone);
    // It is the only thing to say about an unknown failure, when it is short.
    final detail = switch (failure.detail?.trim()) {
      null || '' => null,
      final detail when words.revealed(detail) == usual => null,
      final detail => words.revealed(detail),
    };
    if (!widget.line.isLast) {
      return FcReceipt(text: title, icon: FcIcon.failed);
    }
    final busy = acts.busy;
    final repairs = acts.repairs;
    void take(Remedy remedy) => repairs.take(remedy, failure);
    return ListenableBuilder(
      listenable: Listenable.merge([busy, repairs.made]),
      builder: (context, _) {
        final way = repairs.wayOutOf(failure, info);
        return FcFailure(
          title: title,
          text: switch (way.endsAt) {
            final end? => _untilOf(failure.kind, context, end) ?? usual,
            null => usual,
          },
          detail: detail,
          id: failure.id,
          tone: _isNobodysFault(failure.kind) ? FcTone.neutral : FcTone.danger,
          icon: switch (failure.kind) {
            FailureKind.stepLimit => FcIcon.pause,
            FailureKind.noConnection => FcIcon.offline,
            FailureKind.rateLimited || FailureKind.overloaded => FcIcon.waiting,
            _ => FcIcon.failed,
          },
          action: way.retryAt != null ? null : _verb(words, way.first),
          onAction: switch (way.first) {
            final remedy? when way.retryAt == null => () => take(remedy),
            _ => null,
          },
          busy: busy.value.contains(failure.id),
          other: _verb(words, way.second),
          onOther: switch (way.second) {
            final remedy? => () => take(remedy),
            null => null,
          },
          retryAt: way.retryAt,
          onRetryTime: () => setState(() {}),
        );
      },
    );
  }

  static String? _untilOf(
    FailureKind kind,
    BuildContext context,
    DateTime end,
  ) {
    final time = When.of(context).within.lasting(end);
    return switch (kind) {
      FailureKind.rateLimited => context.words.chatFailLimitUntil(time),
      FailureKind.noCredit => context.words.chatFailCreditUntil(time),
      _ => null,
    };
  }

  /// It passes by itself, or was meant to happen.
  static bool _isNobodysFault(FailureKind kind) => switch (kind) {
    FailureKind.rateLimited ||
    FailureKind.overloaded ||
    FailureKind.stepLimit ||
    FailureKind.noConnection ||
    FailureKind.timeout ||
    FailureKind.interrupted ||
    FailureKind.tooLong => true,
    FailureKind.noAccount ||
    FailureKind.accountRefused ||
    FailureKind.noCredit ||
    FailureKind.modelUnavailable ||
    FailureKind.refused ||
    FailureKind.other => false,
  };

  static String? _verb(Words words, Remedy? remedy) => switch (remedy) {
    Remedy.addAccount => words.chatConnectAccount,
    Remedy.openAccount => words.chatUpdateAccount,
    Remedy.openBilling => words.chatOpenBilling,
    Remedy.chooseModel => words.chatChooseModel,
    Remedy.tryAgain => words.appTryAgain,
    Remedy.goOn => words.chatContinue,
    Remedy.summarize => words.chatSummarize,
    Remedy.newChat => words.chatNewInstead,
    null => null,
  };

  (String, String?) _said(
    Words words,
    String agent,
    ChatFailure failure, {
    required bool isPhone,
  }) {
    final acts = ChatScope.of(context).acts;
    final machine = acts.machineName;
    final provider = acts.repairs.accountOf(failure)?.name ?? failure.provider;
    final detail = failure.detail?.trim();
    return switch (failure.kind) {
      FailureKind.noAccount => (
        words.chatFailNoAccount,
        isPhone
            ? words.chatFailNoAccountMore(agent)
            : words.chatFailNoAccountThere(machine),
      ),
      FailureKind.accountRefused => (
        provider == null
            ? words.chatFailRefusedUnnamed
            : words.chatFailRefused(provider),
        isPhone ? words.chatFailRefusedMore : words.chatFailThere(machine),
      ),
      FailureKind.noCredit => (
        provider == null
            ? words.chatFailCreditUnnamed
            : words.chatFailCredit(provider),
        words.chatFailCreditMore,
      ),
      FailureKind.rateLimited => (
        provider == null
            ? words.chatFailLimitUnnamed
            : words.chatFailLimit(provider),
        words.chatFailLimitMore,
      ),
      FailureKind.overloaded => (
        provider == null
            ? words.chatFailBusyUnnamed
            : words.chatFailBusy(provider),
        words.chatFailBusyMore,
      ),
      FailureKind.modelUnavailable => (
        switch (failure.model) {
          final model? => words.chatFailModel(model),
          null => words.chatFailModelUnnamed,
        },
        words.chatFailModelMore,
      ),
      FailureKind.tooLong => (
        words.chatFailTooLong,
        acts.can(Ability.compact)
            ? words.chatFailTooLongMore
            : words.chatFailTooLongNew,
      ),
      FailureKind.refused => (
        provider == null
            ? words.chatFailDeclinedUnnamed
            : words.chatFailDeclined(provider),
        words.chatFailDeclinedMore,
      ),
      FailureKind.noConnection => (
        isPhone ? words.chatFailNetwork : words.chatFailNetworkThere(machine),
        words.chatFailSafe,
      ),
      FailureKind.timeout => (words.chatFailTimeout, words.chatFailSafe),
      FailureKind.stepLimit => (
        words.chatFailSteps(agent),
        words.chatFailStepsMore,
      ),
      FailureKind.interrupted => (
        words.chatFailInterrupted(agent),
        words.chatFailInterruptedMore,
      ),
      FailureKind.other => (
        words.chatFailOther(agent),
        switch (detail) {
          final detail? when detail.isNotEmpty && detail.length <= 200 =>
            words.revealed(detail),
          _ => words.chatFailSafe,
        },
      ),
    };
  }
}
