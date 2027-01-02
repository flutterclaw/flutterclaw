import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/encode/turn_errors.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../support/hermes_lab.dart';

void main() {
  ProviderView provider({bool isSignedIn = false}) => ProviderView(
    id: 'anthropic',
    name: 'Anthropic',
    baseUrl: Uri.parse('https://api.anthropic.com'),
    auth: const {ProviderAuth.apiKey, ProviderAuth.browser},
    isConfigured: true,
    isSignedIn: isSignedIn,
  );
  const refused = LlmException(LlmFailure.auth, 'No', provider: 'anthropic');

  test('a failure names the provider as people know it', () {
    final surface = errorSurface(refused, providers: [provider()]);
    expect(surface['provider'], 'anthropic');
    expect(surface['provider_label'], 'Anthropic');
    expect(surface['auth_kind'], 'api_key');
  });

  test('a login of the phone is not offered to clients', () {
    final surface = errorSurface(
      refused,
      providers: [provider(isSignedIn: true)],
    );
    expect(surface, isNot(contains('auth_kind')));
  });

  test('a provider that is gone keeps its id', () {
    final surface = errorSurface(refused, providers: const []);
    expect(surface['provider_label'], 'anthropic');
    expect(
      errorSurface(
        const LlmException(LlmFailure.timeout, 'Late'),
        providers: const [],
      ),
      isNot(contains('provider_label')),
    );
  });

  test('a phone without any provider does not speak of a refused key', () {
    const nothing = LlmException(LlmFailure.notConfigured, 'No model');
    final surface = errorSurface(nothing, providers: const []);
    expect(surface['provider_missing'], isTrue);
    expect(surface['layer'], 'auth');
    expect(
      errorSurface(refused, providers: [provider()]),
      isNot(contains('provider_missing')),
    );
  });

  test('a model of the phone that cannot answer is no refused sign-in', () {
    for (final id in [phoneProviderId, downloadedProviderId]) {
      final away = LlmException(
        LlmFailure.notConfigured,
        'The app is not on the screen',
        provider: id,
      );
      final surface = errorSurface(away, providers: const []);
      expect(surface['layer'], 'provider');
      expect(surface['code'], 'unknown');
      expect(surface['retryable'], isTrue);
      expect(failureCodeOf(away), 'unknown');
    }
    expect(failureCodeOf(refused), 'auth');
  });

  test(
    'a chat that is loaded says the same about it as its event did',
    () async {
      final lab = await Lab.open();
      lab.model.otherwise = ScriptedModel.saying('Fine.');
      await lab.phone.ask('Hello');
      final client = await lab.connect();
      final id = lab.phone.sessionId;
      await client.call('session.resume', {'session_id': id});
      lab.phone.runtime.tools.register(FakeTool('works'));
      lab.model
        ..calls('works')
        ..fails(LlmFailure.contextOverflow);
      await client.ask(id, 'Go on');

      final told = client.events.lastWhere((e) => e.type == 'message.complete');
      final surface = told.payload['error_surface'];
      expect(surface, containsPair('code', 'context_overflow'));
      expect(surface, contains('provider'));
      for (final method in ['session.resume', 'session.history']) {
        final answer = await client.call(method, {'session_id': id});
        final row = answer.objects('messages').last;
        expect(row['display_kind'], 'failed_turn');
        expect(row.object('display_metadata'), {
          'error': told.payload['error'],
          'error_surface': surface,
        });
      }
    },
  );

  test('a limit that says when it ends tells it to clients', () async {
    final lab = await Lab.open();
    lab.model.otherwise = ScriptedModel.saying('Fine.');
    await lab.phone.ask('Hello');
    final client = await lab.connect();
    final id = lab.phone.sessionId;
    await client.call('session.resume', {'session_id': id});
    Future<JsonMap> after(LlmFailure failure, Duration? wait) async {
      lab.model.answers(
        (_) => Stream.error(LlmException(failure, 'No', retryAfter: wait)),
      );
      await client.ask(id, 'Go on');
      final told = client.events.lastWhere((e) => e.type == 'message.complete');
      final answer = await client.call('session.history', {'session_id': id});
      final row = answer.objects('messages').last;
      final surface = told.payload.object('error_surface')!;
      expect(row.object('display_metadata'), {
        'error': told.payload['error'],
        'error_surface': surface,
      });
      return surface;
    }

    const wait = Duration(hours: 3, minutes: 12);
    final from = DateTime.now();
    final end = from.add(wait).epochSeconds;
    expect(
      await after(LlmFailure.rateLimit, wait),
      allOf(
        containsPair('code', 'rate_limit'),
        containsPair('resets_at', closeTo(end, 60)),
      ),
    );
    expect(
      await after(LlmFailure.billing, wait),
      containsPair('resets_at', closeTo(end, 60)),
    );
    // The time explains only a limit.
    for (final (failure, wait) in [
      (LlmFailure.overloaded, wait),
      (LlmFailure.rateLimit, null),
      (LlmFailure.rateLimit, const Duration(seconds: -5)),
    ]) {
      expect(await after(failure, wait), isNot(contains('resets_at')));
    }
  });
}
