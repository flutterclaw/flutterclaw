/// Wordings providers use, in lower case. They follow the tables of the Hermes
/// error classifier, which were collected from real failures.
library;

const List<String> contentPolicy = [
  'flagged for possible cybersecurity risk',
  'trusted access for cyber',
  'violates our usage policies',
  "violates openai's usage policies",
  'your request was flagged by',
  'prompt was flagged by our safety',
  'responses cannot be generated due to safety',
  'content_filter',
  'responsibleaipolicyviolation',
  'new_sensitive',
  'content exists risk',
  'data may contain inappropriate content',
  'data_inspection_failed',
  'prompt injection patterns detected',
];

const List<String> dataPolicy = [
  'no endpoints available matching your guardrail',
  'no endpoints available matching your data policy',
  'no endpoints found matching your data policy',
];

/// What somebody has set to be spent. It ends with the month or when they change
/// it, whatever else the message says.
const List<String> spendLimits = [
  'specified api usage limits',
  'specified workspace api usage limits',
  'monthly spending cap',
  'enforced_spend_limit_reached',
];

const List<String> billing = [
  ...spendLimits,
  'insufficient credits',
  'insufficient_quota',
  'insufficient balance',
  'credit balance',
  'credits exhausted',
  'credits have been exhausted',
  'requires available credits',
  'account balance is too low',
  'no usable credits',
  'top up your credits',
  'payment required',
  'billing hard limit',
  'hard billing limit',
  'exceeded your current quota',
  'account is deactivated',
  'plan does not include',
  'out of extra usage',
  'out of funds',
  'balance_depleted',
  'insufficient funds',
  'can only afford',
  'budget limit exceeded',
  'model_not_supported_on_free_tier',
  'not available on the free tier',
  "isn't available on the free tier",
];

/// A server with a strict schema, about a field that it does not know.
const List<String> unknownField = [
  'extra inputs are not permitted',
  'is unsupported',
  'no such field',
  'unknown field',
  'unrecognized request argument',
  'unrecognized field',
  'unknown parameter',
  'unexpected field',
  'additional propert',
  'unknown key',
  'duplicate field',
  'use one reasoning field per message',
];

/// How OpenCode says with 401 or 403 that it knows the key but that nothing pays
/// for the model. Anything else with these numbers is about the key.
const List<String> unpaid = ['insufficient balance', 'subscription required'];

const Set<String> unpaidTypes = {'creditserror', 'entitlementerror'};

const Set<String> billingCodes = {
  // Moonshot, for an account that is suspended.
  'exceeded_current_quota_error',
  'insufficient_quota',
  'billing_error',
  'billing_not_active',
  'payment_required',
  'insufficient_credits',
  'no_usable_credits',
  'balance_depleted',
  'model_not_supported_on_free_tier',
  'member_spend_cap_exceeded',
  'terminal_quota_exhausted',
  'personal-team-blocked:spending-limit',
  'credit_balance_exhausted',
  'organization_spend_limit_exceeded',
  'organization_usage_limit_exceeded',
  'project_spend_limit_exceeded',
  'insufficient_credits_for_paid_model',
  'usage_window_and_credits_exhausted',
  'enforced_spend_limit_reached',
  'subscription_sharing_usage_limit_exceeded',
};

/// Some gateways name a limit this way and answer 401 or 403 all the same.
/// Wording alone does not tell: a refusal of a key may speak of limits too.
const Set<String> limitCodes = {
  'rate_limit_exceeded',
  'rate_limit_error',
  'usage_limit_reached',
};

/// Named windows of a day or more: the balance is used up unless the message
/// also says when it comes back.
const List<String> longQuotaWindows = [
  'tokens per day',
  'daily limit',
  'daily quota',
  'weekly usage limit',
  'weekly limit',
  'reached your session usage limit',
];

/// What only counts for an account as a whole.
const List<String> accountLimits = [
  ...longQuotaWindows,
  'usage limit',
  '5-hour limit',
  '5 hour limit',
  // OpenRouter, for everything that costs nothing.
  'free-models-per-',
];

/// The plans of ChatGPT and of OpenCode.
const Set<String> accountLimitCodes = {
  'usage_limit_reached',
  'gousagelimiterror',
};

const List<String> accountWalls = [
  ...billing,
  ...longQuotaWindows,
  'quota exceeded',
  'quota_exceeded',
  'upgrade for higher limits',
  'key limit exceeded',
  'spending limit',
  'budget limit',
  'requires a subscription',
  'upgrade for access',
];

const List<String> usageLimits = [
  'usage limit',
  'usage_limit_reached',
  'quota',
  'limit exceeded',
];

const List<String> transientLimitSigns = [
  'try again',
  'retry',
  'resets at',
  'reset at',
  'reset in',
  'resets in',
  'reset after',
  'available in',
  'wait',
  'requests remaining',
  'periodic',
  'window',
  'per minute',
  'per second',
];

const List<String> rateLimit = [
  'rate limit',
  'rate_limit',
  'too many requests',
  'throttled',
  'requests per minute',
  'tokens per minute',
  'requests per day',
  'try again in',
  'please retry after',
  'resource exhausted',
  'resource_exhausted',
  'resource-exhausted',
  'resourceexhausted',
  'rate increased too quickly',
  'too many concurrent requests',
  'servicequotaexceededexception',
  'throttling',
];

const List<String> overloaded = [
  'overloaded',
  'server overload',
  'server_overload',
  'upstream model provider is temporarily unavailable',
  'at capacity',
  'over capacity',
  'upstream request failed: [server_error]',
];

const List<String> memoryCeiling = [
  'memory guard',
  'memory limit exceeded',
  'memory_guard_tier',
  'dynamic ceiling',
  'memory ceiling',
  'available memory',
  'out of memory',
  'insufficient memory',
  'prefill would require',
  'predicted peak would',
  'prefill safety cap',
  'metal_cap',
  'prefill_memory_exceeded',
  'prefill_memory_aborted',
];

const List<String> authIn400 = [
  'incorrect api key provided',
  'api key not valid',
  'api_key_invalid',
  'no connected db',
  'no api key passed in',
];

const List<String> auth = [
  'invalid api key',
  'invalid_api_key',
  'incorrect api key',
  'authentication',
  'unauthorized',
  'forbidden',
  'invalid token',
  'token expired',
  'token revoked',
  'access denied',
  'access token has been revoked',
  'bad-credentials',
];

/// Next to the status of another service, the key was looked at all the same.
const List<String> keyJudged = [
  'revoked',
  'invalid api key',
  'invalid_api_key',
  'invalid token',
  'expired',
  'deactivated',
];

const List<String> connectRefused = [
  'all connection attempts failed',
  'connection refused',
  'econnrefused',
  'connection aborted',
  'connection reset by peer',
  'no route to host',
  'network is unreachable',
  'network unreachable',
];

const List<String> regionBlocked = [
  'unsupported_country_region_territory',
  'country, region, or territory not supported',
  'not available in your country',
  'not available in your region',
  'not supported in your region',
  'user location is not supported',
  'region is not supported',
];

const List<String> upstreamBlocked = [
  'your request was blocked',
  'request blocked',
  'sorry, you have been blocked',
  'enable javascript and cookies to continue',
  'cdn-cgi/challenge-platform',
  'cf-browser-verification',
  'challenge-error-text',
  '__cf_chl',
  'cf-error-details',
  'attention required! | cloudflare',
  'unable to load site',
  'cloudflare ray id',
];

const List<String> modelNotFound = [
  'is not a valid model',
  'invalid model',
  'model not found',
  'model_not_found',
  'does not exist',
  'no such model',
  'unknown model',
  'unsupported model',
  'no endpoints found',
  'is no longer free',
  'has been retired',
  'has been decommissioned',
  'model identifier is invalid',
];

const Set<String> modelNotFoundCodes = {
  'model_not_found',
  'model_not_available',
  'model_decommissioned',
  'invalid_model',
};

const List<String> modelEntitlement = [
  'is not supported when using codex with a chatgpt account',
  "you don't have access to the model",
  'do not have access to the model',
  'does not have access to model',
  // LiteLLM, for a key, a team or a user. The key is good for other models.
  'not allowed to access model',
  'must be verified to use the model',
  // Not for summaries of the reasoning, which the model answers without.
  'must be verified to stream',
];

const List<String> replayInvalid = [
  'invalid_encrypted_content',
  'thinking_signature_invalid',
  'could not decrypt the provided encrypted_content',
  'encrypted content could not be decrypted',
  'was not issued to this caller',
  'conflicting authenticated continuation identities',
  'thought signature is not valid',
  'thought_signature is not valid',
  'was provided without its required',
];

/// Together with the word "thinking".
const List<String> thinkingChanged = [
  'signature',
  'cannot be modified',
  'must remain as they were',
  'prefix_mismatch',
  'different conversation',
  'different model',
  'final block in an assistant message',
  'expected `thinking`',
];

const List<String> malformedToolCall = [
  'invalid tool call arguments',
  'invalid tool_call arguments',
  'invalid tool_calls arguments',
  'invalid function call arguments',
  'invalid function_call arguments',
  'tool call arguments are invalid',
  'function call arguments are invalid',
];

const List<String> invalidRequest = [
  'roles must alternate',
  'role must alternate',
  'must alternate between',
  'must have non-empty content',
  'text content blocks must be non-empty',
  'content field is required',
  'at least one message is required',
  'no user query found',
];

const List<String> invalidParameter = [
  'unknown parameter',
  'unsupported parameter',
  'unrecognized request argument',
  'unknown_parameter',
  'unsupported_parameter',
  'extra inputs are not permitted',
];

const List<String> emptyResponse = [
  'returned an empty response',
  'empty response despite retries',
  'model returning empty responses',
  'empty response stream',
];

const List<String> timeout = [
  'timed out',
  'deadline exceeded',
  'connect timeout',
];

const List<String> connection = [
  ...connectRefused,
  'name or service not known',
  'temporary failure in name resolution',
  'eai_again',
  'fetch failed',
  'failed to fetch',
  'upstream connect error',
  'server disconnected',
  'peer closed connection',
  'connection was closed',
  'network connection lost',
  'unexpected eof',
  'incomplete chunked read',
  'connection reset',
  'response ended prematurely',
];
