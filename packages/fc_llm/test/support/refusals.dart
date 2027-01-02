/// What providers answer when a limit is reached, in their own words.
library;

import 'package:fc_core/fc_core.dart';

const String googleDayOfModel =
    'GenerateRequestsPerDayPerProjectPerModel-FreeTier';
const String googleMinuteOfModel =
    'GenerateRequestsPerMinutePerProjectPerModel-FreeTier';

/// Google answers every limit with this sentence and a wait of some seconds.
/// Only the [quota] in the details says which one it is.
JsonMap googleLimit(String quota, {int limit = 20}) => {
  'error': {
    'code': 429,
    'message':
        'You exceeded your current quota, please check your plan and billing '
        'details.\n* Quota exceeded for metric: generativelanguage.googleapis'
        '.com/generate_content_free_tier_requests, limit: $limit, model: '
        'gemini-3.8-flash\nPlease retry in 33.479382043s.',
    'status': 'RESOURCE_EXHAUSTED',
    'details': [
      {
        '@type': 'type.googleapis.com/google.rpc.QuotaFailure',
        'violations': [
          {
            'quotaMetric':
                'generativelanguage.googleapis.com/'
                'generate_content_free_tier_requests',
            'quotaId': quota,
            'quotaValue': '$limit',
          },
        ],
      },
      {
        '@type': 'type.googleapis.com/google.rpc.RetryInfo',
        'retryDelay': '33s',
      },
    ],
  },
};

/// The window of a plan, as the plans of ChatGPT answer.
JsonMap planLimit({required int seconds}) => {
  'error': {
    'type': 'usage_limit_reached',
    'message': 'The usage limit has been reached',
    'plan_type': 'plus',
    'resets_in_seconds': seconds,
  },
};

/// OpenRouter, for all models together that cost nothing.
JsonMap openRouterFreeLimit(DateTime end) => {
  'error': {
    'code': 429,
    'message':
        'Rate limit exceeded: free-models-per-day. Add 10 credits to unlock '
        '1000 free model requests per day',
    'metadata': {
      'headers': {
        'X-RateLimit-Limit': '50',
        'X-RateLimit-Remaining': '0',
        'X-RateLimit-Reset': '${end.millisecondsSinceEpoch}',
      },
    },
  },
};
