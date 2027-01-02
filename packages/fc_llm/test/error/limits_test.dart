import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/error/error_classifier.dart';
import 'package:fc_llm/src/error/provider_error.dart';
import 'package:test/test.dart';

import '../support/refusals.dart';

LlmException _read(
  Object body, {
  Map<String, String> headers = const {},
  String? model,
  DateTime? now,
}) => describeProviderError(
  ProviderError.fromResponse(429, headers, jsonEncode(body)),
  now: now ?? DateTime.utc(2027, 1, 15, 12),
  model: model,
);

Map<String, Object?> _error(String message, {String? code, String? type}) => {
  'error': {'message': message, 'code': ?code, 'type': ?type},
};

void main() {
  group('Google', () {
    test('counts the requests of a day anew at night in California', () {
      for (final (now, wait) in [
        (DateTime.utc(2027, 1, 15, 12), const Duration(hours: 20)),
        (DateTime.utc(2027, 1, 15, 7, 59), const Duration(minutes: 1)),
        (DateTime.utc(2027, 1, 31, 8), const Duration(hours: 24)),
        // The phone is ahead of it.
        (DateTime.utc(2027, 1, 15, 12).toLocal(), const Duration(hours: 20)),
      ]) {
        final error = _read(googleLimit(googleDayOfModel), now: now);
        expect(error.failure, LlmFailure.rateLimit);
        expect(error.retryAfter, wait, reason: '$now');
        expect(error.limitScope, LimitScope.model);
      }
    });

    test('means the seconds when it is about a minute', () {
      final error = _read(googleLimit(googleMinuteOfModel));
      expect(error.failure, LlmFailure.rateLimit);
      expect(error.retryAfter, const Duration(seconds: 33));
      expect(error.limitScope, LimitScope.model);
    });

    test('may count for all models together', () {
      final error = _read(googleLimit('GenerateRequestsPerDayPerProject'));
      expect(error.retryAfter, const Duration(hours: 20));
      expect(error.limitScope, LimitScope.account);
    });

    test('has no allowance for a model outside of the plan', () {
      final error = _read(googleLimit(googleDayOfModel, limit: 0));
      expect(error.failure, LlmFailure.modelEntitlement);
    });
  });

  group('a limit is one of', () {
    for (final (name, body, headers, scope) in [
      (
        'the account: a plan of ChatGPT',
        planLimit(seconds: 600),
        const <String, String>{},
        LimitScope.account,
      ),
      (
        'the account: a plan that names it as the code',
        _error('Come back later, in 20 minutes', code: 'usage_limit_reached'),
        const {'retry-after': '1200'},
        LimitScope.account,
      ),
      (
        'the account: a window of hours',
        _error('Usage limit reached for 5 hour. Try again in 20 minutes'),
        const <String, String>{},
        LimitScope.account,
      ),
      (
        'the account: a week',
        _error('You have hit your weekly limit. Try again in 20 minutes'),
        const <String, String>{},
        LimitScope.account,
      ),
      (
        'the account: all free models of OpenRouter',
        openRouterFreeLimit(DateTime.utc(2027, 1, 15, 12, 20)),
        const <String, String>{},
        LimitScope.account,
      ),
      (
        'the account: a plan of Anthropic',
        _error('This request would exceed the rate limit of your account.'),
        const {
          'retry-after': '1200',
          'anthropic-ratelimit-unified-representative-claim': 'five_hour',
        },
        LimitScope.account,
      ),
      (
        'the model: Groq names it, also for a day',
        _error(
          'Rate limit reached for model `model-a` in organization `org` on '
          'tokens per day (TPD): Limit 100000, Used 99940, Requested 1500. '
          'Please try again in 20m44.16s.',
          code: 'rate_limit_exceeded',
        ),
        const <String, String>{},
        LimitScope.model,
      ),
      (
        'nobody knows: a provider that only says when to come back',
        _error('Too many requests'),
        const {'retry-after': '1200'},
        null,
      ),
    ]) {
      test(name, () {
        final error = _read(body, headers: headers, model: 'Model-A');
        expect(error.failure, LlmFailure.rateLimit);
        expect(error.retryAfter, isNotNull);
        expect(error.limitScope, scope);
      });
    }
  });
}
