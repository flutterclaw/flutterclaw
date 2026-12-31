import '../http/llm_http.dart';
import '../model/error.dart';
import '../provider/provider.dart';
import '../transport/bedrock.dart';
import '../transport/route_call.dart';
import '../wire/sigv4.dart';
import 'opencode_auth.dart';

/// Adds the credential of [call] and the headers of its provider.
///
/// This is the only place where a secret enters a request. It refuses to put
/// one on a connection to another host, or on one without the encryption that
/// the address of the provider asks for. An address without any is one that the
/// user has set up like that.
WireRequest authorize(WireRequest request, RouteCall call, DateTime now) {
  final credential = call.credential;
  final withProfile = request.withHeaders(call.profile.headers);
  if (credential == null) return withProfile;
  final uri = request.uri;
  final target = uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  if (credential.host != target) {
    throw LlmException(
      LlmFailure.notConfigured,
      'The saved key belongs to ${credential.host} and is not sent to $target.',
      provider: call.provider.id,
    );
  }
  if (!uri.isScheme('https') && call.provider.baseUrl.isScheme('https')) {
    throw LlmException(
      LlmFailure.notConfigured,
      'The key of ${call.provider.name} is only sent over HTTPS.',
      provider: call.provider.id,
    );
  }
  return withProfile.withHeaders(switch (credential.kind) {
    CredentialKind.awsKeys => _signature(withProfile, call, credential, now),
    CredentialKind.oauth => {
      'authorization': 'Bearer ${credential.secret}',
      // The workspace that was chosen at the sign-in, as its program sends it.
      if (OpenCodeAuth.owns(credential)) 'x-org-id': ?credential.accountId,
    },
    CredentialKind.apiKey => switch (call.provider.wire) {
      WireFormat.anthropicMessages => {'x-api-key': credential.secret},
      WireFormat.gemini => {'x-goog-api-key': credential.secret},
      _ => {'authorization': 'Bearer ${credential.secret}'},
    },
  }, secrets: call.secrets);
}

Map<String, String> _signature(
  WireRequest request,
  RouteCall call,
  Credential credential,
  DateTime now,
) {
  final keys = AwsKeys.tryParse(credential.secret);
  if (keys == null) {
    throw LlmException(
      LlmFailure.auth,
      'The AWS keys are incomplete.',
      provider: call.provider.id,
    );
  }
  return signAwsRequest(
    method: request.method,
    uri: request.uri,
    body: request.body ?? const [],
    keys: keys,
    region: bedrockRegion(call),
    service: 'bedrock',
    now: now,
    headers: {'content-type': ?request.headers['content-type']},
  );
}
