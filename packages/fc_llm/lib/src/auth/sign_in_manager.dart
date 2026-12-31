import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../model/error.dart';
import '../provider/backend.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import 'chatgpt_auth.dart';
import 'loopback_listener.dart';
import 'oauth_client.dart';
import 'opencode_auth.dart';
import 'pkce.dart';

final Logger _log = Logger('fc.llm.auth');

/// Turns the URL the browser came back with into a credential.
typedef _Exchange = Future<Credential> Function(Uri redirect, CancelToken stop);

/// Runs the sign-ins that wait for the user.
///
/// The browser comes back to a listener on this device. If it cannot, because
/// it runs on another one, the user can paste the address it ended on.
final class SignInManager {
  SignInManager({
    required this._oauth,
    required this._chatGpt,
    required this._openCode,
    required this._clock,
    required this._openRouterSite,
    required this._hostId,
  });

  static const Duration _lifetime = Duration(minutes: 10);

  final OAuthClient _oauth;
  final ChatGptAuth _chatGpt;
  final OpenCodeAuth _openCode;
  final Clock _clock;
  final String _openRouterSite;

  /// Identifies this installation to OpenAI, the same at every sign-in.
  final Future<String> Function() _hostId;
  final Map<String, _Pending> _pending = {};

  /// Starts a sign-in at [provider]. [previous] is the credential to renew,
  /// when an earlier sign-in ended.
  Future<SignIn> start(ProviderConfig provider, {Credential? previous}) async {
    final profile = profileOf(provider);
    final begin = switch (profile.id) {
      'openrouter' => () => _openRouter(provider),
      'openai' => () => _chatGptPlan(provider, previous),
      'opencode-go' => () => _openCodeDevice(provider),
      _ => null,
    };
    if (begin == null) {
      throw LlmException(
        LlmFailure.notConfigured,
        '${provider.name} offers no sign-in to apps. Use an API key.',
        provider: provider.id,
      );
    }
    // The new credential would be bound to a server that has nothing to do
    // with the account.
    if (!profile.owns(provider.baseUrl.host.toLowerCase())) {
      throw LlmException(
        LlmFailure.notConfigured,
        '${provider.name} is set to ${provider.host}, which is not the '
        'service you would sign in to. Use an API key.',
        provider: provider.id,
      );
    }
    return begin();
  }

  Future<SignIn> _openRouter(ProviderConfig provider) async {
    final pkce = Pkce.random();
    final state = randomToken();
    final listener = await LoopbackListener.bind('/openrouter/$state');
    // OpenRouter accepts plain HTTP for "localhost" only.
    final callback = 'http://localhost:${listener.port}${listener.path}';
    return _wait(
      provider,
      listener,
      Uri.parse('$_openRouterSite/auth').replace(
        queryParameters: {
          'callback_url': callback,
          'code_challenge': pkce.challenge,
          'code_challenge_method': 'S256',
        },
      ),
      (redirect, stop) async {
        final answer = redirect.queryParameters;
        final code = answer['code'] ?? '';
        if (code.isEmpty) {
          throw LlmException(
            answer.containsKey('error')
                ? LlmFailure.cancelled
                : LlmFailure.auth,
            'OpenRouter did not confirm the sign-in.',
          );
        }
        final json = await _oauth.postJson(
          Uri.parse('$_openRouterSite/api/v1/auth/keys'),
          {
            'code': code,
            'code_verifier': pkce.verifier,
            'code_challenge_method': 'S256',
          },
          stop,
        );
        final key = json.text('key');
        if (key == null) {
          throw const LlmException(
            LlmFailure.auth,
            'OpenRouter did not return a key.',
          );
        }
        return Credential(
          id: 'openrouter-${randomHex(6)}',
          providerId: provider.id,
          host: provider.host,
          kind: CredentialKind.apiKey,
          secret: key,
          accountId: json.text('user_id'),
          label: 'OpenRouter',
        );
      },
    );
  }

  Future<SignIn> _chatGptPlan(
    ProviderConfig provider,
    Credential? previous,
  ) async {
    final hostId = await _hostId();
    final pkce = Pkce.random();
    final state = randomToken();
    final nonce = randomToken();
    final listener = await LoopbackListener.bind(
      ChatGptAuth.callbackPath,
      state: state,
    );
    // Unlike OpenRouter, OpenAI wants the address and not the name.
    final callback = 'http://127.0.0.1:${listener.port}${listener.path}';
    final known = previous == null ? null : ChatGptAuth.clientOf(previous);
    return _wait(
      provider,
      listener,
      _chatGpt.authorizeUrl(
        redirectUri: callback,
        hostId: hostId,
        state: state,
        nonce: nonce,
        pkce: pkce,
        clientId: known,
      ),
      (redirect, stop) => _chatGpt.exchange(
        provider: provider,
        redirect: redirect,
        redirectUri: callback,
        state: state,
        nonce: nonce,
        pkce: pkce,
        cancel: stop,
        previous: known == null ? null : previous,
      ),
    );
  }

  Future<SignIn> _openCodeDevice(ProviderConfig provider) async {
    final asked = await _openCode.start(CancelToken());
    return _add(
      provider,
      _Pending(
        null,
        (stop) =>
            _openCode.approval(provider, asked.device, asked.interval, stop),
      ),
      asked.page,
      userCode: asked.code,
    );
  }

  SignIn _wait(
    ProviderConfig provider,
    LoopbackListener listener,
    Uri url,
    _Exchange exchange,
  ) {
    return _add(
      provider,
      _Pending(listener, (stop) async {
        final answer = await stop.race<Uri>(listener.redirect);
        return stop.race(exchange(answer, stop));
      }),
      url,
    );
  }

  SignIn _add(
    ProviderConfig provider,
    _Pending pending,
    Uri url, {
    String? userCode,
  }) {
    final id = randomHex(8);
    pending.timer = Timer(
      _lifetime,
      () => _end(id, 'The sign-in took too long.'),
    );
    _pending[id] = pending;
    return SignIn(
      id: id,
      providerId: provider.id,
      url: url,
      userCode: userCode,
      expiresAt: _clock.now().add(_lifetime),
    );
  }

  /// Waits for the browser, or uses [redirect] when the caller already has the
  /// address. All calls for one sign-in get the same answer.
  Future<Credential> finish(String id, {Uri? redirect}) async {
    final pending = _pending[id];
    if (pending == null) {
      throw const LlmException(
        LlmFailure.cancelled,
        'This sign-in is no longer active. Start again.',
      );
    }
    if (redirect != null) {
      bool has(String name) => redirect.queryParameters.containsKey(name);
      final listener = pending.listener;
      if (listener == null ||
          !listener.isOurs(redirect) ||
          !has('code') && !has('error')) {
        throw const LlmException(
          LlmFailure.auth,
          'This address does not belong to this sign-in.',
        );
      }
      listener.take(redirect);
    }
    return pending.result ??= _finish(id, pending);
  }

  Future<Credential> _finish(String id, _Pending pending) async {
    try {
      return await pending.wait(pending.stop);
    } on CancelledException catch (error) {
      throw LlmException(
        LlmFailure.cancelled,
        error.reason ?? 'The sign-in was cancelled.',
      );
    } on FormatException {
      throw const LlmException(
        LlmFailure.auth,
        'The address of the sign-in could not be read.',
      );
    } finally {
      // A code can be used once, so a failed exchange needs a new sign-in.
      _end(id, 'The sign-in has ended.');
    }
  }

  void cancel(String id) => _end(id, 'The sign-in was cancelled.');

  void _end(String id, String reason) {
    final pending = _pending.remove(id);
    if (pending == null) return;
    pending.timer?.cancel();
    pending.stop.cancel(reason);
    unawaited(pending.listener?.close());
  }

  void close() => List.of(_pending.keys).forEach(cancel);
}

final class _Pending {
  _Pending(this.listener, this.wait);

  /// Null where the browser does not come back.
  final LoopbackListener? listener;
  final Future<Credential> Function(CancelToken stop) wait;
  final CancelToken stop = CancelToken();
  Timer? timer;

  /// Set as soon as somebody waits for the end.
  Future<Credential>? result;
}

/// Reads the id of this installation from [directory], or creates it.
///
/// Without a directory, or when it cannot be written, every sign-in counts as
/// a new device, which OpenAI allows but shows to the user.
@internal
Future<String> installationId(String? directory) async {
  if (directory == null) return 'urn:uuid:${newUuid()}';
  final file = File('$directory/chatgpt_host_id');
  try {
    final known = (await file.readAsString()).trim();
    if (known.startsWith('urn:uuid:')) return known;
  } on FileSystemException {
    // First sign-in on this device.
  }
  final id = 'urn:uuid:${newUuid()}';
  try {
    await Directory(directory).create(recursive: true);
    await file.writeAsString(id, flush: true);
  } on FileSystemException catch (error) {
    _log.warning('The id of this device was not saved: $error');
  }
  return id;
}
