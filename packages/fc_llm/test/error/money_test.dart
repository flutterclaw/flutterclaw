import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/error/error_classifier.dart';
import 'package:fc_llm/src/error/provider_error.dart';
import 'package:test/test.dart';

final DateTime _now = DateTime.utc(2026, 1, 15, 12);

LlmException _read(int status, Object body) => describeProviderError(
  ProviderError.fromResponse(status, const {
    'content-type': 'application/json',
  }, body is String ? body : jsonEncode(body)),
  now: _now,
);

Map<String, Object?> _error(
  String message, {
  Object? code,
  String? type,
  String? param,
  Object? details,
  Object? metadata,
}) => {
  'error': {
    'message': message,
    'code': ?code,
    'type': ?type,
    'param': ?param,
    'details': ?details,
    'metadata': ?metadata,
  },
};

void main() {
  group('money', () {
    for (final (who, status, body, failure, after) in [
      (
        'Anthropic, limit the user has set',
        400,
        _error(
          'You have reached your specified API usage limits. You will regain '
          'access on 2026-02-01 at 00:00 UTC.',
          type: 'invalid_request_error',
        ),
        LlmFailure.billing,
        const Duration(days: 16, hours: 12),
      ),
      (
        'Anthropic, limit of a workspace',
        400,
        _error(
          'You have reached your specified workspace API usage limits. You '
          'will regain access on 2026-02-01 at 00:00 UTC.',
          type: 'invalid_request_error',
        ),
        LlmFailure.billing,
        const Duration(days: 16, hours: 12),
      ),
      (
        'Anthropic, limit named in the details',
        429,
        _error(
          'Your usage is limited.',
          type: 'rate_limit_error',
          details: {'error_code': 'enforced_spend_limit_reached'},
        ),
        LlmFailure.billing,
        null,
      ),
      (
        'Google, monthly cap',
        429,
        {
          'error': {
            'code': 429,
            'message':
                'Your project has exceeded its monthly spending cap. Please '
                'go to AI Studio at https://ai.studio/spend to manage your '
                'project spend cap.',
            'status': 'RESOURCE_EXHAUSTED',
          },
        },
        LlmFailure.billing,
        null,
      ),
      (
        'Moonshot, suspended',
        429,
        _error(
          'Your account org-0 <ak-0> is suspended, please check your plan and '
          'billing details',
          type: 'exceeded_current_quota_error',
        ),
        LlmFailure.billing,
        null,
      ),
      (
        'OpenRouter, credit held by requests under way',
        402,
        _error(
          'This request would exceed your available credits given requests '
          'already in flight. Retry shortly, or add credits at '
          'https://openrouter.ai/settings/credits',
          code: 402,
          metadata: {
            'reason': 'in_flight_budget_exhausted',
            'headers': {'Retry-After': '2'},
          },
        ),
        LlmFailure.rateLimit,
        const Duration(seconds: 2),
      ),
      (
        'Z.AI, window of a plan',
        429,
        _error(
          'Usage limit reached for 5 hour. Your limit will reset at '
          '2026-01-15 19:01:25',
          code: '1308',
        ),
        LlmFailure.rateLimit,
        // 19:01:25 in China is 11:01:25 here, which is over.
        null,
      ),
      (
        'OpenAI, organization not verified',
        400,
        _error(
          'Your organization must be verified to stream this model. Please go '
          'to: https://platform.openai.com/settings/organization/general',
          code: 'unsupported_value',
          type: 'invalid_request_error',
          param: 'stream',
        ),
        LlmFailure.modelEntitlement,
        null,
      ),
    ]) {
      test(who, () {
        final error = _read(status, body);
        expect(error.failure, failure);
        if (after != null) expect(error.retryAfter, after);
      });
    }
  });

  group('a key that nobody has judged', () {
    for (final (status, body, failure) in [
      for (final status in [401, 403]) ...[
        (
          status,
          _error('Slow down', code: 'rate_limit_exceeded'),
          LlmFailure.rateLimit,
        ),
        (
          status,
          _error('Invalid key or limit', type: 'rate_limit_error'),
          LlmFailure.rateLimit,
        ),
        (
          status,
          _error(
            'The usage limit has been reached',
            type: 'usage_limit_reached',
          ),
          LlmFailure.billing,
        ),
        (
          status,
          _error('No money', code: 'insufficient_quota'),
          LlmFailure.billing,
        ),
        (
          status,
          'authentication failed (status=503): {"error":"Too many requests"}',
          LlmFailure.overloaded,
        ),
        // Here it was judged.
        (
          status,
          'authentication failed (status=503): token expired',
          LlmFailure.auth,
        ),
        (
          status,
          _error('This key is not valid. Mind the rate limit.'),
          LlmFailure.auth,
        ),
      ],
    ]) {
      test('$status $body', () => expect(_read(status, body).failure, failure));
    }
  });

  test('a model that needs credit leaves the others alone', () {
    for (final status in [400, 429]) {
      final error = _read(
        status,
        _error('Not in the plan', details: {'error_code': 'credits_required'}),
      );
      expect(error.failure, LlmFailure.modelEntitlement);
    }
  });

  test('a limit of a minute is none of money, whatever Google advises', () {
    final error = _read(
      429,
      _error(
        'You exceeded your current quota, please check your plan and billing '
        'details. Please retry in 21s.',
      ),
    );
    expect(error.failure, LlmFailure.rateLimit);
    expect(error.retryAfter, const Duration(seconds: 21));
  });

  test('summaries that need a check of the organization are left out', () {
    final error = _read(
      400,
      _error(
        'Your organization must be verified to generate reasoning summaries.',
        code: 'unsupported_value',
        param: 'reasoning.summary',
      ),
    );
    expect(error.failure, LlmFailure.reasoningMandatory);
  });

  group('the end of a plan', () {
    Duration? of(String text) => _read(429, _error(text)).retryAfter;

    test('is a time of China at Z.AI', () {
      expect(
        of(
          'Usage limit reached for 5 hour. Your limit will reset at 2026-01-15 '
          '22:30:00',
        ),
        const Duration(hours: 2, minutes: 30),
      );
    });

    test('is not used without a zone from anybody else', () {
      expect(of('Your limit will reset at 2026-01-15 22:30:00'), isNull);
    });
  });
}
