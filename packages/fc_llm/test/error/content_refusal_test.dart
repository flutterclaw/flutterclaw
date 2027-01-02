import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/error/error_classifier.dart';
import 'package:fc_llm/src/error/provider_error.dart';
import 'package:test/test.dart';

LlmFailure _read(int status, Object body) => classifyProviderError(
  ProviderError.fromResponse(status, const {}, jsonEncode(body)),
);

void main() {
  for (final (who, status, body) in <(String, int, Object)>[
    (
      'xAI, with the status of a bad key',
      403,
      {
        'code':
            'The caller does not have permission to execute the specified '
            'operation',
        'error':
            'Content violates usage guidelines. Team: 0, API key ID: 0, Model: '
            'grok-4.7, Failed check: SAFETY_CHECK_TYPE_BIO',
      },
    ),
    (
      'Anthropic',
      400,
      {
        'type': 'error',
        'error': {
          'type': 'invalid_request_error',
          'message': 'Output blocked by content filtering policy',
        },
      },
    ),
    (
      'OpenAI, the prompt',
      400,
      {
        'error': {
          'code': 'invalid_prompt',
          'message':
              'Invalid prompt: your prompt was flagged as potentially '
              'violating our usage policy. Please try again with a different '
              'prompt.',
        },
      },
    ),
    (
      'OpenAI, the safety system',
      400,
      {
        'error': {
          'code': 'content_policy_violation',
          'message':
              'Your request was rejected as a result of our safety system.',
        },
      },
    ),
    (
      'OpenAI, only the code',
      400,
      {
        'error': {'code': 'cyber_policy', 'message': 'Not possible.'},
      },
    ),
    (
      'OpenRouter, for the provider behind it',
      400,
      {
        'error': {
          'code': 400,
          'message': 'Provider returned error',
          'metadata': {
            'error_type': 'content_policy_violation',
            'provider_name': 'Azure',
          },
        },
      },
    ),
    (
      'Z.AI',
      400,
      {
        'error': {
          'code': '1301',
          'message':
              'System detected potentially unsafe or sensitive content in '
              'input or generation.',
        },
      },
    ),
    (
      'Moonshot',
      400,
      {
        'error': {
          'type': 'content_filter',
          'message':
              'The request was rejected because it was considered high risk',
        },
      },
    ),
    (
      'DashScope',
      400,
      {
        'code': 'DataInspectionFailed',
        'message': 'Input data may be unsuitable.',
      },
    ),
    (
      'a relay, with the status of a server that failed',
      500,
      {
        'error': {
          'code': 'sensitive_words_detected',
          'message': 'The request has words that are not allowed.',
        },
      },
    ),
  ]) {
    test('$who does not want to answer', () {
      expect(_read(status, body), LlmFailure.contentPolicy);
    });
  }

  for (final (what, status, body, failure)
      in <(String, int, Object, LlmFailure)>[
        (
          'a key of xAI without the right',
          403,
          {
            'code':
                'The caller does not have permission to execute the specified '
                'operation',
            'error': 'The API key is disabled.',
          },
          LlmFailure.auth,
        ),
        (
          'a prompt of OpenAI with an invalid form',
          400,
          {
            'error': {
              'code': 'invalid_prompt',
              'message': "Invalid prompt: 'id' of item 3 is unknown.",
            },
          },
          LlmFailure.formatError,
        ),
      ]) {
    test('$what is not a refusal of the content', () {
      expect(_read(status, body), failure);
    });
  }
}
