import 'package:fc_core/fc_core.dart';

import '../catalog/discovery.dart';
import '../catalog/free_models.dart';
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
    final account = await prove(call, cancel);
    final label = credential.label ?? account.name;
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
      hasCredit: account.hasCredit,
    );
  }

  /// Asks with the credential of [call] and returns what the provider tells: the
  /// name of the key, and [Credential.hasCredit].
  Future<({String? name, bool? hasCredit})> prove(
    RouteCall call,
    CancelToken cancel,
  ) async {
    switch (call.profile.keyCheck) {
      case KeyCheck.openRouterKey:
        final json = await _discovery.getJson(
          call,
          apiUri(call.provider.baseUrl, const ['key']),
          cancel,
        );
        final key = json.object('data');
        // Free tier is an account that has never bought credit. Of one that has,
        // this does not say whether any is left.
        final isFreeTier = key?.boolean('is_free_tier');
        return (
          name: key?.text('label'),
          hasCredit: isFreeTier == null ? null : !isFreeTier,
        );
      case KeyCheck.models:
        await _listModels(call, cancel);
      case KeyCheck.generate:
        return (name: null, hasCredit: await _generate(call, cancel));
    }
    return (name: null, hasCredit: null);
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

  /// Whether the account could pay for a word. Null when that stays open.
  Future<bool?> _generate(RouteCall call, CancelToken cancel) async {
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
      return isFree(call.model) ? null : true;
    } on LlmException catch (error) {
      switch (error.failure) {
        case LlmFailure.billing when mindsBilling:
          rethrow;
        // The provider knew the account, which is all that was asked.
        case LlmFailure.billing:
          return false;
        case LlmFailure.rateLimit ||
            LlmFailure.upstreamRateLimit ||
            LlmFailure.overloaded ||
            LlmFailure.modelNotFound ||
            LlmFailure.modelEntitlement ||
            LlmFailure.incompleteResponse:
          return null;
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
