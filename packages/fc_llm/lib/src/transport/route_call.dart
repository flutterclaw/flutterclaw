import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../model/content.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import 'effort.dart';

/// One attempt at one model, with everything an encoder needs to know.
@immutable
final class RouteCall {
  const RouteCall({
    required this.request,
    required this.provider,
    required this.profile,
    required this.model,
    this.credential,
    this.replayFrom = 0,
    this.leaveReasoningAlone = false,
    this.hasOtherLimitField = false,
    this.leaveThoughtsOut = false,
    this.clock = const SystemClock(),
  });

  final LlmRequest request;
  final ProviderConfig provider;
  final ProviderProfile profile;
  final ModelInfo model;
  final Credential? credential;

  /// Messages before this index are sent without their [ReplayState], because
  /// the provider refused it once.
  final int replayFrom;

  /// The route refused a request that controlled reasoning.
  final bool leaveReasoningAlone;

  /// The route refused the field that the limit of an answer is usually sent in.
  final bool hasOtherLimitField;

  /// The route refused the field for the thoughts of earlier answers.
  final bool leaveThoughtsOut;

  /// Turns the points in time inside error messages into waits.
  final Clock clock;

  String get modelId => model.ref.model;

  /// The longest answer to ask for. More than the model can write is refused.
  int? get answerLimit => switch ((request.maxOutputTokens, model.maxOutput)) {
    (final wanted?, final most?) => min(wanted, most),
    (final wanted, _) => wanted,
  };

  /// Name of the field for the limit of an answer in chat completions. Servers
  /// of one's own pass it on to models that only know the new name.
  String get limitField {
    const old = 'max_tokens';
    const now = 'max_completion_tokens';
    final usual = profile.id == 'custom' && _newLimit.hasMatch(modelId)
        ? now
        : profile.maxTokensField;
    return !hasOtherLimitField
        ? usual
        : usual == old
        ? now
        : old;
  }

  static final RegExp _newLimit = RegExp(
    r'(?:^|/)(?:gpt-[56]|o[134])(?![a-z0-9])[^/]*$',
    caseSensitive: false,
  );

  /// The request is paid by the user's ChatGPT plan, which accepts fewer
  /// fields than an API key.
  bool get isChatGptPlan => profile.id == 'openai' && isSignIn;

  /// The account was connected by signing in, not with a key.
  bool get isSignIn => credential?.kind == CredentialKind.oauth;

  /// Everything in the credential that must never show up in a message.
  List<String> get secrets {
    final secret = credential?.secret;
    return [
      ?secret,
      if (secret != null && credential!.kind == CredentialKind.awsKeys)
        ...secret.split(':').skip(1),
    ];
  }

  /// The reasoning effort to ask for, or null to say nothing about it.
  ReasoningEffort? get effort =>
      leaveReasoningAlone ? null : request.effort ?? gentlerEffort(model);

  /// Provider state that may be sent back with message [index], if any.
  ReplayState? replayOf(int index, String format) {
    final state = request.messages[index].replay;
    if (state == null || index < replayFrom) return null;
    final own =
        state.format == format &&
        state.host == provider.host &&
        state.model == modelId;
    return own ? state : null;
  }
}
