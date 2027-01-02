import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../model/error.dart';

/// What to do after a failed attempt.
@immutable
sealed class Recovery {
  const Recovery();
}

/// Same model and credential again, after [wait].
final class RepeatAfter extends Recovery {
  const RepeatAfter(this.wait);

  final Duration wait;
}

/// Renew the access token, then try again.
final class RenewToken extends Recovery {
  const RenewToken();
}

/// Try the next credential of the provider.
final class SwitchCredential extends Recovery {
  const SwitchCredential();
}

/// Send the request again without provider state from earlier answers.
final class DropReplay extends Recovery {
  const DropReplay();
}

/// Send the request again without telling the model how much to think.
final class LeaveReasoning extends Recovery {
  const LeaveReasoning();
}

/// Send the request again with the limit of the answer in the other field.
final class SwapLimitField extends Recovery {
  const SwapLimitField();
}

/// Send the request again without the thoughts of earlier answers, whose field
/// this server does not know.
final class LeaveThoughts extends Recovery {
  const LeaveThoughts();
}

/// Send the request again without tools.
final class LeaveTools extends Recovery {
  const LeaveTools();
}

/// Send the request again for an answer of at most [tokens].
final class ShortenAnswer extends Recovery {
  const ShortenAnswer(this.tokens);

  final int tokens;
}

/// Send the request again over chat completions.
final class UseChat extends Recovery {
  const UseChat();
}

/// Go on with the next model the user chose, if there is one.
final class NextModel extends Recovery {
  const NextModel();
}

/// Another attempt cannot help, on this or on any other model.
final class GiveUp extends Recovery {
  const GiveUp();
}

/// What has happened to one model during one request.
final class RouteProgress {
  int attempts = 0;

  /// Attempts that failed for reasons that pass by themselves.
  int transientFailures = 0;
  final Set<String> renewed = {};
  final Set<String> limited = {};
  bool replayDropped = false;
  bool reasoningLeft = false;
  bool toolsLeft = false;
  bool limitFieldSwapped = false;
  bool thoughtsLeft = false;
  bool answerShortened = false;
}

/// Decides how to recover. It has no state and does nothing itself, so every
/// combination can be tested as a table.
final class RetryPolicy {
  const RetryPolicy();

  /// Attempts at one model that follow each other quickly.
  static const int maxAttempts = 3;

  /// Longest wait for a provider's own limit while something else could be
  /// tried instead, or when what was asked for can be done without. Somebody who
  /// writes from a messenger or has put the phone away waits for the answer just
  /// like somebody who looks at the chat.
  static const Duration maxWait = Duration(seconds: 30);

  /// The tokens that are enough for an answer with real work in it, such as a
  /// call that writes a file.
  static const int usefulAnswer = 4000;

  /// Longest wait when nobody else can answer. The alternative is to break off
  /// work that only needed a moment. After that long it is no moment any more.
  static const Duration maxPatience = Duration(minutes: 10);

  /// Waits after the quick attempts, for what passes within minutes. The user
  /// sees when it goes on and can stop it.
  static const List<Duration> patience = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 60),
    Duration(seconds: 60),
  ];

  /// Without an internet connection the request waits for it elsewhere, so a
  /// network that fails nevertheless is a wrong address more often than not.
  /// Not so at a server that [hasAnswered] a moment ago: there it is a tunnel, a
  /// lift or the change from Wi-Fi to mobile data.
  static bool _passesInMinutes(
    LlmFailure failure, {
    required bool hasAnswered,
  }) => switch (failure) {
    LlmFailure.network => hasAnswered,
    LlmFailure.rateLimit ||
    LlmFailure.upstreamRateLimit ||
    LlmFailure.overloaded ||
    LlmFailure.serverError ||
    LlmFailure.timeout => true,
    _ => false,
  };

  /// Backoff for failures that pass by themselves.
  static ({Duration base, Duration cap}) pace({required bool isForeground}) =>
      isForeground
      ? (
          base: const Duration(milliseconds: 1500),
          cap: const Duration(seconds: 30),
        )
      : (base: const Duration(seconds: 5), cap: const Duration(seconds: 120));

  /// [isTurn] when somebody waits for the answer itself, and not for a title or
  /// a summary that can be done without. [hasAnswered] when the provider has done
  /// so since the work began. [spent] is how long this model has been asked
  /// already. [addedLevel] when the request had a level of thinking that nobody
  /// has chosen.
  Recovery decide(
    LlmException error,
    RouteProgress progress, {
    required bool isTurn,
    required bool hasAnswered,
    required Duration spent,
    required RetryBackoff backoff,
    required bool hasOtherModel,
    required bool hasOtherCredential,
    required String? credentialId,
    required bool canRenew,
    required bool hadReplay,
    required bool controlledReasoning,
    required bool offeredTools,
    required bool refusesLimitField,
    required bool canUseChat,
    required int? affordableTokens,
    bool refusedThoughts = false,
    bool addedLevel = false,
  }) {
    final isPatient = isTurn && !hasOtherModel;
    Recovery repeat() {
      final failures = ++progress.transientFailures;
      final stated = error.retryAfter;
      // Each silence costs minutes, which somebody else needs for the answer.
      final quick = error.failure == LlmFailure.timeout && hasOtherModel
          ? maxAttempts - 1
          : maxAttempts;
      if (failures < quick) {
        final wait = stated ?? backoff.delayFor(failures);
        return wait > (isPatient ? maxPatience : maxWait)
            ? const NextModel()
            : RepeatAfter(wait);
      }
      final step = failures - maxAttempts;
      if (!isPatient ||
          step >= patience.length ||
          !_passesInMinutes(error.failure, hasAnswered: hasAnswered)) {
        return const NextModel();
      }
      final least = patience[step];
      final wait = stated != null && stated > least ? stated : least;
      return spent + wait > maxPatience ? const NextModel() : RepeatAfter(wait);
    }

    switch (error.failure) {
      case LlmFailure.auth:
        if (canRenew &&
            credentialId != null &&
            progress.renewed.add(credentialId)) {
          return const RenewToken();
        }
        return hasOtherCredential
            ? const SwitchCredential()
            : const NextModel();
      case LlmFailure.keyRestricted when canUseChat:
        return const UseChat();
      // What is left is enough for a shorter answer than the longest one. Very
      // short ones are for when nobody else can answer. Another key may be worse
      // than this one, which only asking it would tell.
      case LlmFailure.billing
          when affordableTokens != null &&
              !progress.answerShortened &&
              (!hasOtherCredential && !hasOtherModel ||
                  affordableTokens >= usefulAnswer):
        progress.answerShortened = true;
        return ShortenAnswer(affordableTokens);
      // Another key can belong to an organization that has the model.
      case LlmFailure.authPermanent ||
          LlmFailure.keyRestricted ||
          LlmFailure.billing ||
          LlmFailure.modelEntitlement ||
          LlmFailure.modelNotFound:
        return hasOtherCredential
            ? const SwitchCredential()
            : const NextModel();
      case LlmFailure.rateLimit:
        // One more try with the same account, whose prompt cache is warm.
        final isFirst = progress.limited.add(credentialId ?? '');
        final wait = error.retryAfter;
        if (hasOtherCredential &&
            (!isFirst || wait != null && wait > maxWait)) {
          return const SwitchCredential();
        }
        return repeat();
      case LlmFailure.overloaded ||
          LlmFailure.serverError ||
          LlmFailure.timeout ||
          LlmFailure.network ||
          LlmFailure.incompleteResponse ||
          LlmFailure.unknown:
        return repeat();
      case LlmFailure.upstreamRateLimit:
        // The key is fine, so another one of the same provider would meet the
        // same limit.
        return hasOtherModel ? const NextModel() : repeat();
      case LlmFailure.upstreamBlocked ||
          LlmFailure.regionBlocked ||
          LlmFailure.tls ||
          LlmFailure.notConfigured:
        return const NextModel();
      case LlmFailure.replayInvalid:
        if (!hadReplay || progress.replayDropped) return const GiveUp();
        progress.replayDropped = true;
        return const DropReplay();
      case LlmFailure.reasoningMandatory:
        if (!controlledReasoning || progress.reasoningLeft) {
          return const GiveUp();
        }
        progress.reasoningLeft = true;
        return const LeaveReasoning();
      // An agent that can only talk is worth more than an error, and the model
      // is the one the user chose.
      case LlmFailure.toolsUnsupported:
        if (!offeredTools || progress.toolsLeft) return const GiveUp();
        progress.toolsLeft = true;
        return const LeaveTools();
      case LlmFailure.formatError
          when refusesLimitField && !progress.limitFieldSwapped:
        progress.limitFieldSwapped = true;
        return const SwapLimitField();
      // Here and not by dropping the state: the thoughts stay good for a server
      // that knows them.
      case LlmFailure.formatError
          when refusedThoughts && !progress.thoughtsLeft:
        progress.thoughtsLeft = true;
        return const LeaveThoughts();
      // A level that nobody asked for must not be what ends a chat, whatever
      // the words of the refusal are.
      case LlmFailure.formatError when addedLevel && !progress.reasoningLeft:
        progress.reasoningLeft = true;
        return const LeaveReasoning();
      case LlmFailure.contextOverflow ||
          LlmFailure.payloadTooLarge ||
          LlmFailure.imageTooLarge ||
          LlmFailure.imageCorrupt ||
          LlmFailure.imageRefused ||
          LlmFailure.dataPolicy ||
          LlmFailure.contentPolicy ||
          LlmFailure.formatError ||
          LlmFailure.cancelled:
        return const GiveUp();
    }
  }
}
