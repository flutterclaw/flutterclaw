import '../model/error.dart';
import '../model/live.dart';
import '../model/request.dart';
import '../provider/provider.dart';
import '../router/credential_pool.dart';
import '../router/router_core.dart';
import 'live_models.dart';

/// With which model and which key a call is made, and what is tried when a
/// server refuses that.
final class LiveChoice {
  LiveChoice._(this._core, this.provider, LiveRequest request, this._keys)
    : _models = [...request.models],
      _spare = [..._keys],
      _hasLanguage = request.language != null;

  /// Throws an [LlmException] when there is no key.
  static Future<LiveChoice> of(
    RouterCore core,
    ProviderConfig provider,
    LiveRequest request,
  ) async {
    final keys = [
      for (final credential in await core.pool.usable(provider))
        if (credential.kind == CredentialKind.apiKey) credential,
    ];
    if (keys.isEmpty) {
      throw LlmException(
        LlmFailure.notConfigured,
        '${provider.name} has no key for ${provider.host}.',
        provider: provider.id,
      );
    }
    return LiveChoice._(core, provider, request, keys);
  }

  final RouterCore _core;
  final ProviderConfig provider;
  final List<Credential> _keys;
  final List<ModelRef> _models;
  final bool _hasLanguage;

  /// Keys left to try. The first one is in use.
  List<Credential> _spare;

  /// Not every model knows every language, and one that does not refuses the
  /// call.
  bool withLanguage = true;

  ModelRef get model => _models.first;

  Credential get key => _spare.first;

  bool get hasSpareKey => _spare.length > 1;

  LiveTraits get traits =>
      liveTraits(provider, model) ??
      (throw LlmException(
        LlmFailure.modelNotFound,
        '${model.model} is not a model for calls.',
        provider: provider.id,
        model: model.model,
      ));

  void worked() => _core.pool.succeeded(provider, key, model: model.model);

  /// Changes what [error] is about. False when nothing is left to change. In
  /// the middle of a call the model stays, because another one would be another
  /// voice.
  Future<bool> change(LlmException error, {required bool keepsModel}) async {
    final needsUser = CredentialPool.needsUser(error);
    if (needsUser ||
        error.failure == LlmFailure.rateLimit ||
        error.failure == LlmFailure.modelEntitlement) {
      // A key that may not make calls can still be good for conversations.
      if (needsUser && error.failure != LlmFailure.keyRestricted) {
        await _core.pool.failed(provider, key, error);
      }
      if (hasSpareKey) {
        _spare.removeAt(0);
        return true;
      }
      if (needsUser) return false;
    } else if (withLanguage &&
        _hasLanguage &&
        error.failure != LlmFailure.modelNotFound) {
      withLanguage = false;
      return true;
    }
    if (keepsModel || _models.length < 2) return false;
    _models.removeAt(0);
    _spare = [..._keys];
    withLanguage = true;
    return true;
  }
}
