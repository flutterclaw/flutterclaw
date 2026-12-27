import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import 'support/lab.dart';

/// Signing in at a gateway that knows users, with PKCE and socket tickets.
///
/// Run with `dart run live/sign_in.dart [scenario ...]`.
Future<void> main(List<String> arguments) => runScenarios(arguments, {
  'probe': _probe,
  'sign-in': _signIn,
  'renewal': _renewal,
  'sign-out': _signOut,
  'refused': _refused,
});

HermesRemote _remote(CredentialStore store) => HermesRemote(
  address: GatewayAddress.parse(Lab.gatedAddress),
  credentials: store,
  identity: const HermesClientIdentity(version: '2.0.0'),
  httpClient: Lab.client(),
);

Future<void> _probe() async {
  final probe = HermesServerProbe(
    (address) => IoRequester(
      address,
      userAgent: 'FlutterClaw/2.0.0',
      client: Lab.client(),
    ),
  );
  final found = await probe.find(GatewayAddress.parse('127.0.0.1:9121'));
  expect(found.status.requiresSignIn, 'No sign-in required');
  expect(found.status.supportsBrowserSignIn, 'No browser sign-in');
  expect(found.status.providers.single.usesPassword, 'No password provider');
  final open = await probe.find(GatewayAddress.parse(Lab.openAddress));
  expect(!open.status.requiresSignIn, 'Sign-in required');
  try {
    // The scripted model answers here, not Hermes.
    await probe.find(GatewayAddress.parse('http://127.0.0.1:18999'));
    throw StateError('Another server was taken for Hermes');
  } on HermesFailure catch (failure) {
    expect(failure.kind == HermesFailureKind.wrongAddress, '$failure');
  }
}

/// Does what the user would do in the browser: open the page, type the
/// password of the lab, follow the way back to the app.
Future<void> _browser(Uri page) async {
  final client = Lab.client();
  try {
    final request = await client.getUrl(page)
      ..followRedirects = false;
    final response = await request.close();
    await response.drain<void>();
    expect(response.statusCode == 302, 'Got ${response.statusCode}');
    final login = await client.postUrl(page.resolve('/auth/password-login'))
      ..cookies.addAll(response.cookies)
      ..headers.contentType = ContentType.json
      ..write(
        jsonEncode({
          'provider': 'basic',
          'username': 'lab',
          'password': 'lab-password-12345',
          'next': '',
        }),
      );
    final answer = await login.close();
    final body = await utf8.decodeStream(answer);
    final next = tryDecodeJsonObject(body)?.str('next');
    expect(next != null, 'The login answered ${answer.statusCode}');
    final back = await (await client.getUrl(Uri.parse(next!))).close();
    final text = await utf8.decodeStream(back);
    expect(text.contains('signed in'), 'The last page is wrong');
  } finally {
    client.close(force: true);
  }
}

Future<HermesRemote> _signedIn(CredentialStore store) async {
  final remote = _remote(store);
  remote.connection.start();
  try {
    await remote.connection.whenConnected();
    throw StateError('Connected without signing in');
  } on HermesFailure catch (failure) {
    expect(failure.kind == HermesFailureKind.signInNeeded, '$failure');
  }
  await remote.signIn(openBrowser: _browser, provider: 'basic');
  await remote.connection.whenConnected();
  return remote;
}

Future<void> _signIn() async {
  final remote = await _signedIn(MemoryCredentialStore());
  try {
    expect((await remote.api.settings.me()).id == 'lab', 'Wrong user');
    final chat = await Chat.start(remote);
    final done = await chat.turn('Hello [[tool]]');
    expect(done.status == TurnStatus.complete, 'Ended with ${done.outcome}');
  } finally {
    await remote.close();
  }
}

/// A sign-in that has just run out is renewed once, by all requests together.
Future<void> _renewal() async {
  final store = MemoryCredentialStore();
  final remote = await _signedIn(store);
  final old = store.credentials! as SignInCredentials;
  await remote.close();
  store.credentials = SignInCredentials(
    accessToken: old.accessToken,
    refreshToken: old.refreshToken,
    expiresAt: DateTime.now(),
    provider: old.provider,
    userId: old.userId,
    loginId: old.loginId,
  );
  final again = _remote(store);
  try {
    again.connection.start();
    await Future.wait([
      again.connection.whenConnected(),
      for (var i = 0; i < 5; i++) again.api.settings.me(),
    ]);
    final renewed = store.credentials! as SignInCredentials;
    expect(renewed.refreshToken != old.refreshToken, 'Not renewed');
    await again.api.settings.me();
  } finally {
    await again.signOut();
    await again.close();
  }
}

Future<void> _signOut() async {
  final store = MemoryCredentialStore();
  final remote = await _signedIn(store);
  final other = _remote(MemoryCredentialStore(store.credentials));
  try {
    other.connection.start();
    await other.connection.whenConnected();
    // Ends the sockets of this sign-in everywhere, with code 4401.
    final blocked = other.connection.states
        .firstWhere((state) => state is HermesBlocked)
        .timeout(const Duration(seconds: 15));
    await remote.signOut();
    expect(store.credentials == null, 'The credentials are still there');
    final state = await blocked as HermesBlocked;
    expect(
      state.failure.kind == HermesFailureKind.signInNeeded,
      'Blocked by ${state.failure}',
    );
  } finally {
    await other.close();
    await remote.close();
  }
}

Future<void> _refused() async {
  final remote = _remote(
    MemoryCredentialStore(const AccessKeyCredentials('not-the-key-of-it')),
  );
  try {
    remote.connection.start();
    await remote.connection.whenConnected();
    throw StateError('Connected with a wrong key');
  } on HermesFailure catch (failure) {
    expect(failure.kind == HermesFailureKind.signInNeeded, '$failure');
  } finally {
    await remote.close();
  }
}
