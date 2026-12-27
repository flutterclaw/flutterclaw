import 'package:fc_gateway/src/hermes/encode/turn_errors.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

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
}
