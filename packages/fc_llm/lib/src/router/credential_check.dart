import 'package:fc_core/fc_core.dart';

import '../catalog/discovery.dart';
import '../model/content.dart';
import '../model/error.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../transport/openai_chat.dart';
import '../transport/route_call.dart';
import 'attempt.dart';

/// Finds out whether a credential works, as cheaply as the provider allows.
final class CredentialCheck {
  const CredentialCheck(
    this._discovery,
    this._runner, {
    this.mindsBilling = false,
  });

  final ModelDiscovery _discovery;
  final AttemptRunner _runner;

  /// Whether an account without credit counts as one that does not work.
  final bool mindsBilling;

  /// Returns [credential] with what the provider said about the account.
  Future<Credential> run(
    RouteCall call,
    Credential credential,
    CancelToken cancel,
  ) async {
    final name = await prove(call, cancel);
    final label = credential.label ?? name;
    final current = call.credential ?? credential;
    return Credential(
      id: current.id,
      providerId: current.providerId,
      host: current.host,
      kind: current.kind,
      secret: current.secret,
      refreshToken: current.refreshToken,
      expiresAt: current.expiresAt,
      accountId: current.accountId,
      label: label ?? _masked(current),
    );
  }

  /// Asks with the credential of [call] and returns the name of the key, if the
  /// provider tells it.
  Future<String?> prove(RouteCall call, CancelToken cancel) async {
    switch (call.profile.keyCheck) {
      case KeyCheck.openRouterKey:
        final json = await _discovery.getJson(
          call,
          apiUri(call.provider.baseUrl, const ['key']),
          cancel,
        );
        return json.object('data')?.text('label');
      case KeyCheck.models:
        await _listModels(call, cancel);
      case KeyCheck.generate:
        await _generate(call, cancel);
    }
    return null;
  }

  Future<void> _listModels(RouteCall call, CancelToken cancel) async {
    try {
      await _discovery.list(call, cancel, withDetails: false);
    } on LlmException catch (error) {
      // A server of one's own need not have a list.
      final isMissing = error.status == 404 || error.status == 405;
      if (!isMissing || call.profile.id != 'custom') rethrow;
    }
  }

  Future<void> _generate(RouteCall call, CancelToken cancel) async {
    final request = LlmRequest(
      models: call.request.models,
      system: SystemPrompt.none,
      messages: [LlmMessage.user('Hi')],
      cancel: cancel,
      maxOutputTokens: 16,
      pacing: CachePacing.oneShot,
    );
    try {
      await _runner.run(
        RouteCall(
          request: request,
          provider: call.provider,
          profile: call.profile,
          model: call.model,
          credential: call.credential,
        ),
        (_) {},
        cancel,
      );
    } on LlmException catch (error) {
      switch (error.failure) {
        case LlmFailure.billing when mindsBilling:
          rethrow;
        // The provider knew the account, which is all that was asked.
        case LlmFailure.billing ||
            LlmFailure.rateLimit ||
            LlmFailure.upstreamRateLimit ||
            LlmFailure.overloaded ||
            LlmFailure.modelNotFound ||
            LlmFailure.modelEntitlement ||
            LlmFailure.incompleteResponse:
          return;
        default:
          rethrow;
      }
    }
  }

  /// Enough of a key to tell two apart.
  static String? _masked(Credential credential) {
    final secret = credential.kind == CredentialKind.awsKeys
        ? credential.secret.split(':').first
        : credential.secret;
    if (credential.kind == CredentialKind.oauth || secret.length < 16) {
      return null;
    }
    return '…${secret.substring(secret.length - 4)}';
  }
}
