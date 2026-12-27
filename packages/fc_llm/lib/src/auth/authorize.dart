import 'dart:io';

import '../http/llm_http.dart';
import '../model/error.dart';
import '../provider/provider.dart';
import '../transport/bedrock.dart';
import '../transport/route_call.dart';
import '../wire/sigv4.dart';

/// Adds the credential of [call] and the headers of its provider.
///
/// This is the only place where a secret enters a request. It refuses to put
/// one on a connection to another host, or on one that anybody nearby can
/// read.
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
  if (uri.scheme != 'https' && !_isPrivate(uri.host, call.provider)) {
    throw LlmException(
      LlmFailure.notConfigured,
      'Keys are only sent over HTTPS. Change the address of '
      '${call.provider.name}.',
      provider: call.provider.id,
    );
  }
  return withProfile.withHeaders(switch (credential.kind) {
    CredentialKind.awsKeys => _signature(withProfile, call, credential, now),
    CredentialKind.oauth => {'authorization': 'Bearer ${credential.secret}'},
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

/// Servers at home rarely have certificates. Addresses of private networks and
/// of VPNs such as Tailscale count as home.
bool _isPrivate(String host, ProviderConfig provider) {
  if (provider.isLocal ||
      host == 'localhost' ||
      host.endsWith('.local') ||
      host.endsWith('.ts.net')) {
    return true;
  }
  final address = InternetAddress.tryParse(host);
  if (address == null) return false;
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) return bytes[0] & 0xfe == 0xfc;
  return switch (bytes) {
    [10, ...] || [192, 168, ...] => true,
    [172, final second, ...] => second >= 16 && second < 32,
    [100, final second, ...] => second >= 64 && second < 128,
    _ => false,
  };
}
