import 'dart:convert';

import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/error/error_classifier.dart';
import 'package:fc_llm/src/error/provider_error.dart';
import 'package:fc_llm/src/error/retry_after.dart';
import 'package:test/test.dart';

ProviderError _of(
  int status,
  Object body, [
  Map<String, String> headers = const {},
]) => ProviderError.fromResponse(
  status,
  headers,
  body is String ? body : jsonEncode(body),
);

Map<String, Object?> _openAi(String message, {String? code, String? type}) => {
  'error': {'message': message, 'code': ?code, 'type': ?type},
};

Map<String, Object?> _claude(String type, String message) => {
  'type': 'error',
  'error': {'type': type, 'message': message},
};

void main() {
  final table = <(String, int, Object, LlmFailure)>[
    // Keys and accounts.
    (
      'OpenAI, wrong key',
      401,
      _openAi('Incorrect API key provided', code: 'invalid_api_key'),
      LlmFailure.auth,
    ),
    (
      'OpenCode, no plan',
      403,
      _openAi('OpenCode Go subscription required.', type: 'EntitlementError'),
      LlmFailure.billing,
    ),
    (
      'OpenCode, nothing left to pay with',
      401,
      _openAi('Insufficient balance', type: 'CreditsError'),
      LlmFailure.billing,
    ),
    (
      'OpenCode, wrong key',
      401,
      _openAi('Invalid API key.', type: 'AuthError'),
      LlmFailure.auth,
    ),
    (
      'Claude, wrong key',
      401,
      _claude('authentication_error', 'invalid x-api-key'),
      LlmFailure.auth,
    ),
    (
      'Google, wrong key comes as 400',
      400,
      {
        'error': {
          'code': 400,
          'message': 'API key not valid. Please pass a valid API key.',
          'status': 'INVALID_ARGUMENT',
          'details': [
            {'reason': 'API_KEY_INVALID'},
          ],
        },
      },
      LlmFailure.auth,
    ),
    (
      '401 of a proxy that cannot reach its upstream',
      401,
      'cannot connect to upstream',
      LlmFailure.timeout,
    ),
    (
      'OpenRouter, no credits',
      402,
      _openAi(
        'Insufficient credits. Add more using https://openrouter.ai/credits',
      ),
      LlmFailure.billing,
    ),
    (
      'OpenAI, no quota comes as 429',
      429,
      _openAi(
        'You exceeded your current quota, please check your plan and billing details',
        code: 'insufficient_quota',
      ),
      LlmFailure.billing,
    ),
    (
      'Claude, no credits comes as 400',
      400,
      _claude(
        'invalid_request_error',
        'Your credit balance is too low to access the Anthropic API.',
      ),
      LlmFailure.billing,
    ),
    (
      '402 with a limit that resets',
      402,
      _openAi('Usage limit reached. Try again in 5 minutes'),
      LlmFailure.rateLimit,
    ),
    // Limits and capacity.
    ('plain 429', 429, _openAi('Rate limit exceeded'), LlmFailure.rateLimit),
    (
      '429 that means overload',
      429,
      _openAi('The model is overloaded'),
      LlmFailure.overloaded,
    ),
    (
      'OpenRouter, limit of the upstream',
      429,
      {
        'error': {
          'message': 'Provider returned error',
          'code': 429,
          'metadata': {'provider_name': 'DeepInfra', 'raw': 'rate limited'},
        },
      },
      LlmFailure.upstreamRateLimit,
    ),
    (
      'Claude, overloaded',
      529,
      _claude('overloaded_error', 'Overloaded'),
      LlmFailure.overloaded,
    ),
    ('503', 503, 'Service Unavailable', LlmFailure.overloaded),
    ('500', 500, _openAi('The server had an error'), LlmFailure.serverError),
    (
      'Cloudflare 524',
      524,
      '<html><title>524: A timeout occurred</title></html>',
      LlmFailure.timeout,
    ),
    // Size.
    (
      'OpenAI, too long',
      400,
      _openAi(
        "This model's maximum context length is 128000 tokens. However, your messages resulted in 130000 tokens.",
        code: 'context_length_exceeded',
      ),
      LlmFailure.contextOverflow,
    ),
    (
      'Claude, too long',
      400,
      _claude(
        'invalid_request_error',
        'prompt is too long: 210000 tokens > 200000 maximum',
      ),
      LlmFailure.contextOverflow,
    ),
    (
      'Google, too long',
      400,
      _openAi(
        'The input token count (1200000) exceeds the maximum number of tokens allowed (1048576).',
      ),
      LlmFailure.contextOverflow,
    ),
    (
      'Groq, 413 about tokens',
      413,
      _openAi(
        'Request too large for model on tokens per minute (TPM): Limit 8000, Requested 12000',
      ),
      LlmFailure.contextOverflow,
    ),
    (
      '413 about bytes',
      413,
      'Request body exceeds 32 MB',
      LlmFailure.payloadTooLarge,
    ),
    (
      'llama.cpp, too long comes as 500',
      500,
      _openAi(
        'the request exceeds the available context size, try increasing it',
      ),
      LlmFailure.contextOverflow,
    ),
    (
      'image too large',
      400,
      _claude(
        'invalid_request_error',
        'messages.0.content.0.image.source.base64: image exceeds 5 MB maximum',
      ),
      LlmFailure.imageTooLarge,
    ),
    for (final (status, message) in const [
      (404, 'No endpoints found that support image input'),
      (400, 'This model does not support image input'),
      (400, 'Model does not support images.'),
      (400, 'image_url is not supported by this model'),
      (400, 'Vision is not supported'),
      (400, 'llava-text is not a multimodal model'),
      (
        500,
        'image input is not supported - hint: if this is unexpected, you may '
            'need to provide the mmproj',
      ),
      (
        422,
        'Failed to deserialize the JSON body into the target type: '
            'messages[0]: unknown variant `image_url`, expected `text`',
      ),
      (400, 'Too many images provided. This model supports up to 5 images'),
      (400, 'At most 1 image(s) may be provided in one prompt.'),
      (400, 'Exceeded limit on max data-uri per request: 250'),
    ])
      (
        'pictures refused: $message',
        status,
        _openAi(message),
        LlmFailure.imageRefused,
      ),
    (
      'many pictures, each too large',
      400,
      _claude(
        'invalid_request_error',
        'messages.1.content.0.image.source.base64.data: At least one of the '
            'image dimensions exceed max allowed size for many-image requests: '
            '2000 pixels',
      ),
      LlmFailure.imageTooLarge,
    ),
    (
      'pictures per minute',
      429,
      _openAi('Too many images per minute', code: 'rate_limit_exceeded'),
      LlmFailure.rateLimit,
    ),
    (
      'a model that makes no pictures',
      400,
      _openAi('This model does not support image generation'),
      LlmFailure.formatError,
    ),
    (
      'Claude, output limit too high',
      400,
      _claude(
        'invalid_request_error',
        'max_tokens: 200000 > 128000, which is the maximum allowed number of output tokens for claude-opus-5-6',
      ),
      LlmFailure.formatError,
    ),
    (
      'Azure, output limit too high',
      400,
      _openAi(
        'max_tokens is too large: 65536. This model supports at most 32768 completion tokens, whereas you provided 65536.',
      ),
      LlmFailure.formatError,
    ),
    (
      'OpenAI, output limit too high',
      400,
      {
        'error': {
          'message': "Invalid 'max_output_tokens': integer above maximum value. Expected a value <= 128000, but got 900000 instead.",
          'param': 'max_output_tokens',
          'code': 'integer_above_max_value',
        },
      },
      LlmFailure.formatError,
    ),
    (
      'vLLM, no room for the output',
      400,
      _openAi(
        "'max_tokens' or 'max_completion_tokens' is too large: 32000. This model's maximum context length is 8192 tokens and your request has 5000 input tokens.",
      ),
      LlmFailure.contextOverflow,
    ),
    (
      'OpenAI, one request above the limit per minute',
      429,
      _openAi(
        'Request too large for gpt-6.2-sol on tokens per min (TPM): Limit 30000, Requested 40036. The input or output tokens must be reduced in order to run successfully.',
        code: 'rate_limit_exceeded',
      ),
      LlmFailure.contextOverflow,
    ),
    // Models.
    (
      'OpenAI, unknown model',
      404,
      _openAi(
        'The model `gpt-9` does not exist or you do not have access to it.',
        code: 'model_not_found',
      ),
      LlmFailure.modelNotFound,
    ),
    (
      'Claude, unknown model',
      404,
      _claude('not_found_error', 'model: claude-sonnet-4-5-20250514'),
      LlmFailure.modelNotFound,
    ),
    (
      'Google, unknown model',
      404,
      _openAi('models/gemini-1.0 is not found for API version v1beta'),
      LlmFailure.modelNotFound,
    ),
    (
      'Ollama, unknown model',
      404,
      {'error': "model 'llama9' not found"},
      LlmFailure.modelNotFound,
    ),
    // Policies.
    (
      'OpenRouter, data policy',
      404,
      _openAi(
        'No endpoints found matching your data policy (Free model publication)',
      ),
      LlmFailure.dataPolicy,
    ),
    (
      'OpenAI, region',
      403,
      _openAi(
        'Country, region, or territory not supported',
        code: 'unsupported_country_region_territory',
      ),
      LlmFailure.regionBlocked,
    ),
    (
      'OpenRouter, moderation is not about the key',
      403,
      {
        'error': {
          'code': 403,
          'message': 'openai/gpt-6.2-sol requires moderation on OpenAI. Your input was flagged for "violence".',
          'metadata': {
            'reasons': ['violence'],
            'flagged_input': '...',
            'provider_name': 'OpenAI',
          },
        },
      },
      LlmFailure.contentPolicy,
    ),
    (
      'ChatGPT plan, use not granted',
      403,
      _openAi('Not authorized', code: 'chatpass_v2_scope_not_authorized'),
      LlmFailure.authPermanent,
    ),
    // Requests.
    (
      'Claude, foreign signature',
      400,
      _claude(
        'invalid_request_error',
        'messages.1.content.0: Invalid `signature` in `thinking` block',
      ),
      LlmFailure.replayInvalid,
    ),
    (
      'Anthropic, an answer that ends with thinking',
      400,
      _claude(
        'invalid_request_error',
        'messages.3: The final block in an assistant message cannot be '
            '`thinking`.',
      ),
      LlmFailure.replayInvalid,
    ),
    (
      'Anthropic, thinking that is missing',
      400,
      _claude(
        'invalid_request_error',
        'messages.1.content.0.type: Expected `thinking` or '
            '`redacted_thinking`, but found `tool_use`.',
      ),
      LlmFailure.replayInvalid,
    ),
    (
      'OpenAI, reasoning without what it led to',
      400,
      _openAi(
        "Item 'rs_1' of type 'reasoning' was provided without its required "
        'following item.',
      ),
      LlmFailure.replayInvalid,
    ),
    (
      'OpenAI, foreign reasoning',
      400,
      _openAi(
        'The encrypted content could not be verified.',
        code: 'invalid_encrypted_content',
      ),
      LlmFailure.replayInvalid,
    ),
    (
      'OpenRouter, sealed reasoning at another endpoint',
      404,
      {
        'error': {
          'message': 'Your request contains encrypted reasoning or compaction content that was produced under a different model. Encrypted payloads can only be replayed to the endpoint that created them. Send this conversation to the original model, or start a new conversation without the encrypted items.',
          'code': 404,
          'metadata': {'pinned_endpoint_slug': 'openai/a|azure'},
        },
      },
      LlmFailure.replayInvalid,
    ),
    (
      'effort not supported',
      400,
      {
        'error': {
          'message':
              "Unsupported value: 'minimal' is not supported with this model.",
          'param': 'reasoning.effort',
          'code': 'unsupported_value',
        },
      },
      LlmFailure.reasoningMandatory,
    ),
    (
      'vLLM, a level that it does not know',
      400,
      _openAi(
        "[{'type': 'literal_error', 'loc': ('body', 'reasoning_effort'), "
        "'msg': \"Input should be 'none', 'low', 'medium' or 'high'\", "
        "'input': 'max'}]",
      ),
      LlmFailure.reasoningMandatory,
    ),
    (
      'FastAPI, a level that it does not know',
      422,
      {
        'detail': [
          {
            'type': 'literal_error',
            'loc': ['body', 'reasoning_effort'],
            'msg':
                "Input should be 'none', 'minimal', 'low', 'medium', 'high' "
                "or 'xhigh'",
          },
        ],
      },
      LlmFailure.reasoningMandatory,
    ),
    (
      'FastAPI, no level at all',
      422,
      {
        'detail': [
          {
            'type': 'extra_forbidden',
            'loc': ['body', 'reasoning_effort'],
            'msg': 'Extra inputs are not permitted',
          },
        ],
      },
      LlmFailure.reasoningMandatory,
    ),
    (
      'a server in Rust, no level at all',
      422,
      _openAi('unknown field `reasoning_effort`, expected one of `model`'),
      LlmFailure.reasoningMandatory,
    ),
    (
      'FastAPI, a level of something else',
      422,
      {
        'detail': [
          {
            'type': 'literal_error',
            'loc': ['body', 'tool_choice'],
            'msg': "Input should be 'none' or 'auto'",
          },
        ],
      },
      LlmFailure.formatError,
    ),
    (
      'Ollama, no tools',
      400,
      _openAi('registry.ollama.ai/library/gemma3:12b does not support tools'),
      LlmFailure.toolsUnsupported,
    ),
    (
      'OpenRouter, no tools',
      404,
      _openAi(
        'No endpoints found that support tool use. To learn more about '
        'provider routing, visit: https://openrouter.ai/docs/provider-routing',
      ),
      LlmFailure.toolsUnsupported,
    ),
    (
      'Gemini, no tools',
      400,
      _openAi('Function calling is not enabled for models/gemma-3-27b-it'),
      LlmFailure.toolsUnsupported,
    ),
    (
      'Groq, no tools',
      400,
      _openAi('`tool calling` is not supported with this model'),
      LlmFailure.toolsUnsupported,
    ),
    (
      'Bedrock, no tools',
      400,
      {'message': "This model doesn't support tool use in streaming mode."},
      LlmFailure.toolsUnsupported,
    ),
    (
      'OpenAI, no tools',
      400,
      {
        'error': {
          'message':
              "Unsupported parameter: 'tools' is not supported with this "
              'model.',
          'param': 'tools',
          'code': 'unsupported_parameter',
        },
      },
      LlmFailure.toolsUnsupported,
    ),
    (
      'vLLM, not told how the model asks for tools',
      400,
      _openAi(
        '"auto" tool choice requires --enable-auto-tool-choice and '
        '--tool-call-parser to be set',
      ),
      LlmFailure.toolsUnsupported,
    ),
    (
      'llama.cpp, not told how the model asks for tools',
      500,
      _openAi('tools param requires --jinja flag'),
      LlmFailure.toolsUnsupported,
    ),
    for (final status in const [401, 403])
      (
        'LiteLLM, a key that is not for this model, $status',
        status,
        _openAi(
          "key not allowed to access model. This key can only access models=['a"
          "']. Tried to access b",
        ),
        LlmFailure.modelEntitlement,
      ),
    (
      'Gemini, a model outside of the free plan',
      429,
      _openAi(
        'You exceeded your current quota, please check your plan and billing '
        'details.\n* Quota exceeded for metric: generativelanguage.googleapis'
        '.com/generate_content_free_tier_requests, limit: 0, model: '
        'gemini-3-pro\nPlease retry in 32.4s.',
      ),
      LlmFailure.modelEntitlement,
    ),
    (
      'Gemini, the free plan used up for now',
      429,
      _openAi(
        'You exceeded your current quota, please check your plan and billing '
        'details.\n* Quota exceeded for metric: generativelanguage.googleapis'
        '.com/generate_content_free_tier_requests, limit: 10, model: '
        'gemini-3-flash\nPlease retry in 12.1s.',
      ),
      LlmFailure.rateLimit,
    ),
    (
      'no tools while thinking',
      400,
      _openAi('Function calling is not supported when thinking is enabled'),
      LlmFailure.reasoningMandatory,
    ),
    (
      'one bad tool',
      400,
      _openAi(
        "Invalid 'tools[3].function.name': string does not match pattern.",
      ),
      LlmFailure.formatError,
    ),
    (
      'Claude, a PDF with a password',
      400,
      _claude(
        'invalid_request_error',
        'messages.0.content.0.pdf.source.base64.data: The PDF specified is password protected.',
      ),
      LlmFailure.formatError,
    ),
    (
      'Claude, a PDF with too many pages',
      400,
      _claude(
        'invalid_request_error',
        'messages.0.content.0.pdf.source.base64.data: A maximum of 100 PDF pages may be provided.',
      ),
      LlmFailure.formatError,
    ),
    (
      'anything else',
      400,
      _openAi('messages: roles must alternate'),
      LlmFailure.formatError,
    ),
    ('418', 418, 'teapot', LlmFailure.formatError),
    // Too long, in the words of others.
    (
      'OpenCode Go, too long',
      400,
      _openAi('Input too long: model context limit 1048576 tokens exceeded'),
      LlmFailure.contextOverflow,
    ),
    (
      'LM Studio, too long',
      400,
      {'error': 'Cannot truncate prompt with n_keep (15028) >= n_ctx (7424)'},
      LlmFailure.contextOverflow,
    ),
    (
      'Z.AI, too long',
      400,
      _openAi('Prompt too long', code: '1261'),
      LlmFailure.contextOverflow,
    ),
    (
      'BytePlus Ark, too long',
      400,
      _openAi(
        'Input exceeds the context limit (262144 tokens)',
        code: 'InvalidParameter',
      ),
      LlmFailure.contextOverflow,
    ),
    for (final (param, failure) in [
      ('input', LlmFailure.contextOverflow),
      ('messages', LlmFailure.contextOverflow),
      ('tools', LlmFailure.formatError),
      ('input[3].content', LlmFailure.formatError),
    ])
      (
        'OpenAI, too many in $param',
        400,
        {
          'error': {
            'message':
                "Invalid '$param': array too long. Expected an array with maximum length 128, but got an array with length 131 instead.",
            'code': 'array_above_max_length',
            'param': param,
          },
        },
        failure,
      ),
    (
      'the length of an answer as text',
      400,
      _openAi(
        "Invalid type for 'max_tokens': expected an integer, but got a string instead.",
      ),
      LlmFailure.formatError,
    ),
    (
      'an answer shorter than allowed',
      400,
      _openAi(
        "Invalid 'max_tokens': integer below minimum value. Expected a value >= 16, but got 1 instead.",
        code: 'integer_below_min_value',
      ),
      LlmFailure.formatError,
    ),
  ];
  for (final (name, status, body, expected) in table) {
    test(name, () {
      expect(classifyProviderError(_of(status, body)), expected);
    });
  }

  test('the code of an AWS error is the bare name', () {
    final error = _of(
      400,
      {'message': 'Slow down'},
      {'x-amzn-errortype': 'ThrottlingException:http://internal.amazon.com/x'},
    );
    expect(error.type, 'ThrottlingException');
    expect(describeProviderError(error, now: DateTime(2027)).code, error.type);
  });

  group('retry after', () {
    final now = DateTime.utc(2027, 1, 4, 9);
    Duration? of(Object body, [Map<String, String> headers = const {}]) =>
        retryAfterOf(_of(429, body, headers), now);

    test('reads the headers', () {
      expect(of('', {'retry-after': '12'}), const Duration(seconds: 12));
      expect(
        of('', {'retry-after-ms': '1500'}),
        const Duration(milliseconds: 1500),
      );
      expect(
        of('', {'retry-after': 'Mon, 04 Jan 2027 09:01:00 GMT'}),
        const Duration(minutes: 1),
      );
      expect(of('', {'retry-after': 'Mon, 04 Jan 2027 08:00:00 GMT'}), isNull);
    });

    test('reads the body', () {
      expect(
        of(_openAi('Please try again in 1m30s.')),
        const Duration(seconds: 90),
      );
      expect(
        of({
          'error': {
            'message': 'Quota',
            'details': [
              {'retryDelay': '41s'},
            ],
          },
        }),
        const Duration(seconds: 41),
      );
      expect(
        of(
          {
            'error': {'message': 'x', 'resets_in_seconds': 30},
          },
          {'retry-after': '1'},
        ),
        const Duration(seconds: 30),
      );
      expect(of(_openAi('No idea')), isNull);
    });
  });
}
