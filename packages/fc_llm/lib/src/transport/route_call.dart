import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../model/content.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';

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

  /// Turns the points in time inside error messages into waits.
  final Clock clock;

  String get modelId => model.ref.model;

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
  ReasoningEffort? get effort => leaveReasoningAlone ? null : request.effort;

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
