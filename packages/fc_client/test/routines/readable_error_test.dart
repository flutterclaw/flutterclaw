import 'package:fc_client/fc_client.dart';
import 'package:test/test.dart';

void main() {
  test('a sentence stays as it is', () {
    for (final text in [
      'The provider has a limit that was reached.',
      'The model did not answer within 2 minutes.',
      'Der Anbieter antwortet nicht: bitte später versuchen.',
    ]) {
      expect(readableError(text), text);
    }
  });

  test('the name of an exception in front of a sentence is left out', () {
    expect(
      readableError('RuntimeError: Agent was interrupted by a restart'),
      'Agent was interrupted by a restart',
    );
  });

  test('what only a developer understands is none', () {
    for (final text in [
      null,
      ' ',
      'RuntimeError: Error code: 401 - {"error": {"message": "bad key"}}',
      'HTTP 429: Too many requests',
      'FailoverError: No API key found for provider "x". Run openclaw_auth',
      'schedule error: TypeError: x is undefined',
      'Traceback (most recent call last)',
      'connect ECONNREFUSED http://localhost:1234',
      'It failed\n  at run (cron.js:12)',
    ]) {
      expect(readableError(text), isNull, reason: text);
    }
  });
}
