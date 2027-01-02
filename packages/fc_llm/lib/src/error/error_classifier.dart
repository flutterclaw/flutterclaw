import 'package:fc_core/fc_core.dart';

import '../http/safe_text.dart';
import '../model/error.dart';
import 'content_refusal.dart';
import 'error_codes.dart';
import 'error_patterns.dart' as words;
import 'limit_scope.dart';
import 'provider_error.dart';
import 'retry_after.dart';
import 'size_patterns.dart' as sizes;

/// Turns a refusal into an exception that is safe to show. [isSignIn] when it
/// was a sign-in that was refused, not a key. [model] is the one that was asked.
LlmException describeProviderError(
  ProviderError error, {
  required DateTime now,
  Iterable<String> secrets = const [],
  bool isSignIn = false,
  String? model,
}) {
  final failure = switch (classifyProviderError(error)) {
    // Nobody chose the permissions of a sign-in; a new one brings them all.
    LlmFailure.keyRestricted when isSignIn => LlmFailure.auth,
    final failure => failure,
  };
  final text = safeText(error.message, secrets: secrets);
  final code = error.code.isEmpty ? error.type : error.code;
  return LlmException(
    failure,
    text.isEmpty ? LlmException.withoutReason(error.status) : text,
    status: error.status,
    code: code.isEmpty ? null : safeText(code, secrets: secrets, limit: 80),
    retryAfter: retryAfterOf(error, now),
    limitScope: failure == LlmFailure.rateLimit
        ? limitScopeOf(error, model: model)
        : null,
  );
}

/// "You have insufficient permissions for this operation. Missing scopes:
/// api.responses.write", in lower case. OpenAI says it with 401 and with 403.
final RegExp _missingScopes = RegExp(r'\bmissing scopes?: *([a-z]\S*)');

/// Whether a key was refused only because it may not use the Responses API.
bool lacksResponses(LlmException error) =>
    error.failure == LlmFailure.keyRestricted &&
    (_missingScopes
            .firstMatch(error.message.toLowerCase())?[1]
            ?.startsWith('api.responses.') ??
        false);

/// Whether the server refused a request because it does not know the field with
/// the thoughts of earlier answers, or not both of their names together.
/// Another one insists on that field and names it as well.
bool refusesThoughts(LlmException error) {
  final text = error.message.toLowerCase();
  return error.failure == LlmFailure.formatError &&
      _thoughtsField.hasMatch(text) &&
      _has(text, words.unknownField);
}

// Alone, the short name is also that of a setting of the request.
final RegExp _thoughtsField = RegExp(
  r'\breasoning_(?:content|details)\b|\bmessages\b.{0,80}\breasoning\b|'
  r'one reasoning field per message|duplicate field.{0,4}reasoning\b',
);

/// OpenRouter: "You requested up to 65536 tokens, but can only afford 7117."
final RegExp _affordable = RegExp(r'\bcan only afford (\d[\d,]*)');

/// How long an answer may still be when the credit does not cover the longest
/// one. Null when nothing is said about it, or when too little is left to say
/// anything with.
int? affordableTokens(LlmException error) {
  final text = _affordable.firstMatch(error.message)?[1];
  final tokens = text == null ? null : int.tryParse(text.replaceAll(',', ''));
  if (tokens == null || error.failure != LlmFailure.billing) return null;
  // The provider counts the prompt a little differently each time.
  const margin = 64;
  const least = 512;
  return tokens - margin < least ? null : tokens - margin;
}

/// Whether [error] says that the provider does not know [field].
bool refusesField(LlmException error, String field) =>
    error.message.contains(field) && _unknownField.hasMatch(error.message);

final RegExp _unknownField = RegExp(
  'unsupported parameter|not supported with this model|unrecognized|'
  'unknown (?:field|parameter|argument)|unexpected|extra inputs',
  caseSensitive: false,
);

/// Decides why a provider refused a request.
///
/// The order matters and follows Hermes: phrases that mean the same with every
/// status, then the status, then the structured code, then the wording.
LlmFailure classifyProviderError(ProviderError error) {
  final text = error.haystack;
  final code = error.code.toLowerCase();
  final type = error.type.toLowerCase();
  return _anyStatus(error, text, code) ??
      _byStatus(error, text, code, type) ??
      failureOfCode(code) ??
      failureOfCode(type) ??
      _byWording(error, text);
}

bool _has(String text, List<String> patterns) => patterns.any(text.contains);

LlmFailure? _anyStatus(ProviderError error, String text, String code) {
  if (code == 'subscription_sharing_user_not_eligible' ||
      code.startsWith('chatpass_v2_')) {
    return LlmFailure.authPermanent;
  }
  if (refusesContent(error, text)) return LlmFailure.contentPolicy;
  if (_has(text, words.dataPolicy)) return LlmFailure.dataPolicy;
  if (text.contains('blocked for a previous policy violation')) {
    return LlmFailure.authPermanent;
  }
  if (_rejectsReplay(text, code)) return LlmFailure.replayInvalid;
  if (_rejectsTools(error, text, code)) return LlmFailure.toolsUnsupported;
  // Said with 400, 404, 422 and 500. With 429 it is about pictures a minute.
  if (error.status != 429 && sizes.imageRefused.hasMatch(text)) {
    return LlmFailure.imageRefused;
  }
  return null;
}

/// A model that takes no tools, or a server that was started without what it
/// needs for them. Tools that are refused only together with something else are
/// not meant.
final RegExp _noTools = RegExp(
  // Ollama, Bedrock, DeepSeek and LiteLLM.
  r"(?:(?:does not|doesn't|do not) support (?:tools\b|"
  r"(?:tool|function)[ -](?:use|calls?|calling)\b|parameters: [\[{]'tools')|"
  // Gemini, Mistral, Groq and OpenAI.
  r"(?:(?:tool|function)[ -](?:use|calls?|calling)|\btools)['`\x22]? "
  r'(?:is|are) not (?:enabled|supported|available)|'
  'no endpoints found that support tool use|'
  // vLLM and llama.cpp.
  'requires --enable-auto-tool-choice|tools param requires --jinja)'
  '(?! (?:when|while|if|together|in combination))',
);

bool _rejectsTools(ProviderError error, String text, String code) =>
    _noTools.hasMatch(text) ||
    code == 'unsupported_parameter' && error.error.str('param') == 'tools';

bool _rejectsReplay(String text, String code) =>
    code == 'invalid_encrypted_content' ||
    code == 'thinking_signature_invalid' ||
    _has(text, words.replayInvalid) ||
    text.contains('encrypted content') && text.contains('verified') ||
    text.contains('thinking') &&
        (_has(text, words.thinkingChanged) ||
            text.contains('redacted_thinking') && text.contains('invalid'));

LlmFailure? _byStatus(
  ProviderError error,
  String text,
  String code,
  String type,
) {
  final status = error.status;
  return switch (status) {
    null => null,
    >= 300 && < 400 => LlmFailure.formatError,
    400 => _status400(error, text, code),
    401 => _status401(error, text, code, type),
    402 => _status402(error, text),
    403 => _status403(error, text, code, type),
    404 => _status404(text, code),
    408 => LlmFailure.timeout,
    413 => _status413(text),
    422 => _status422(error, text, code),
    429 => _status429(error, text, code),
    503 || 529 => _overflowInServerError(text) ?? LlmFailure.overloaded,
    504 || >= 520 && <= 524 => LlmFailure.timeout,
    >= 500 => _status5xx(text, code),
    >= 400 => LlmFailure.formatError,
    _ => null,
  };
}

final RegExp _connectToUpstream = RegExp(
  r"\b(?:cannot|can't|could not|couldn't|unable to|failed to) connect to "
  r'(?:the )?(?:upstream|backend|host|server|origin|endpoint|deployment)\b',
);

/// "authentication failed (status=503): ...": the service in front of the model
/// passes on that the one behind it has failed.
final RegExp _wrappedStatus = RegExp(
  r'\b(?:authentication failed|failed to authenticate)\s*'
  r'\(\s*(?:http\s+)?(?:status\s*[:=]\s*)?(429|5\d\d)\s*\)',
);

/// What a 401 or 403 is about that did not judge the key. Nothing is wrong with
/// the key then, and no token must be renewed for it.
LlmFailure? _behindAuth(ProviderError error, String text, String code) {
  if (error.codes.any(words.billingCodes.contains)) return LlmFailure.billing;
  if (error.codes.any(words.limitCodes.contains)) {
    return _status429(error, text, code);
  }
  if (_has(text, words.keyJudged)) return null;
  return switch (_wrappedStatus.firstMatch(text)?[1]) {
    null => null,
    '429' => LlmFailure.rateLimit,
    '503' || '529' => LlmFailure.overloaded,
    '504' || '522' || '524' => LlmFailure.timeout,
    _ => LlmFailure.serverError,
  };
}

bool _isUnpaid(String text, String type) =>
    words.unpaidTypes.contains(type) || _has(text, words.unpaid);

LlmFailure _status401(
  ProviderError error,
  String text,
  String code,
  String type,
) {
  if (_missingScopes.hasMatch(text)) return LlmFailure.keyRestricted;
  if (_isUnpaid(text, type)) return LlmFailure.billing;
  // A proxy that cannot reach its upstream may answer 401 without ever having
  // looked at the key.
  if (_has(text, words.connectRefused) || _connectToUpstream.hasMatch(text)) {
    return LlmFailure.timeout;
  }
  if (_has(text, words.modelEntitlement)) return LlmFailure.modelEntitlement;
  return _behindAuth(error, text, code) ?? LlmFailure.auth;
}

LlmFailure _status402(ProviderError error, String text) =>
    // OpenRouter sets credit aside for requests that still run.
    error.metadata.str('reason') == 'in_flight_budget_exhausted' ||
        _has(text, words.usageLimits) && _has(text, words.transientLimitSigns)
    ? LlmFailure.rateLimit
    : LlmFailure.billing;

LlmFailure _status403(
  ProviderError error,
  String text,
  String code,
  String type,
) {
  if (_missingScopes.hasMatch(text)) return LlmFailure.keyRestricted;
  final region =
      _has(text, words.regionBlocked) || words.regionBlocked.contains(code);
  final wall =
      _isUnpaid(text, type) ||
      _has(text, words.accountWalls) ||
      text.contains('resource_exhausted') ||
      text.contains('resource exhausted');
  if (type == 'permission_error' || type == 'permission_denied') {
    if (region) return LlmFailure.regionBlocked;
    if (wall) return LlmFailure.billing;
    return LlmFailure.modelEntitlement;
  }
  if (wall || words.billingCodes.contains(code)) return LlmFailure.billing;
  if (region) return LlmFailure.regionBlocked;
  if (_has(text, words.upstreamBlocked)) return LlmFailure.upstreamBlocked;
  if (_has(text, words.modelEntitlement)) return LlmFailure.modelEntitlement;
  if (_behindAuth(error, text, code) case final LlmFailure other) return other;
  if (retryAfterInText(error.message) != null) return LlmFailure.rateLimit;
  if (code == 'upstream_unavailable' || _has(text, words.overloaded)) {
    return LlmFailure.overloaded;
  }
  return LlmFailure.auth;
}

LlmFailure _status404(String text, String code) {
  if (words.billingCodes.contains(code) || _has(text, words.accountWalls)) {
    return LlmFailure.billing;
  }
  if (_namesMissingModel(text) || words.modelNotFoundCodes.contains(code)) {
    return LlmFailure.modelNotFound;
  }
  // Anthropic: {"type": "not_found_error", "message": "model: claude-…"}.
  if (text.startsWith('model:')) return LlmFailure.modelNotFound;
  // Google: "models/… is not found for API version v1beta".
  if (text.contains('models/') && text.contains('not found')) {
    return LlmFailure.modelNotFound;
  }
  return LlmFailure.unknown;
}

final RegExp _bytes = RegExp(r'\b\d+(?:\.\d+)?\s*(?:bytes?|[kmg]i?b)\b');
final RegExp _tokens = RegExp(
  r'\(tpm\)|\b(?:\d[\d,]*[km]?\s*tokens?|tokens?\s*(?:per minute|/min|limit)|'
  r'too many tokens|prompt is too long|(?:maximum )?context (?:length|size)|'
  r'maximum context)\b',
);

LlmFailure _status413(String text) {
  if (_bytes.hasMatch(text) || _has(text, sizes.payloadTooLarge)) {
    return LlmFailure.payloadTooLarge;
  }
  if (_tokens.hasMatch(text)) return LlmFailure.contextOverflow;
  if (_has(text, words.rateLimit)) return LlmFailure.rateLimit;
  return LlmFailure.payloadTooLarge;
}

LlmFailure _status422(ProviderError error, String text, String code) {
  if (_rejectsReasoningControl(error, text, code)) {
    return LlmFailure.reasoningMandatory;
  }
  if (_has(text, sizes.tokenOverflow)) return LlmFailure.contextOverflow;
  return _image(text) ?? LlmFailure.formatError;
}

LlmFailure _status429(ProviderError error, String text, String code) {
  if (error.codes.any(words.billingCodes.contains) ||
      _has(text, words.spendLimits)) {
    return LlmFailure.billing;
  }
  if (error.codes.contains(_creditsRequired)) {
    return LlmFailure.modelEntitlement;
  }
  if (_notInPlan.hasMatch(text)) return LlmFailure.modelEntitlement;
  if (_has(text, sizes.requestAboveRate)) return LlmFailure.contextOverflow;
  if (_has(text, words.overloaded)) return LlmFailure.overloaded;
  if (error.upstreamProvider != null) return LlmFailure.upstreamRateLimit;
  final transient =
      _has(text, words.transientLimitSigns) ||
      retryAfterOf(error, DateTime.utc(1970)) != null;
  if (transient) return LlmFailure.rateLimit;
  if (_has(text, words.longQuotaWindows)) return LlmFailure.billing;
  final wall =
      error.codes.contains('usage_limit_reached') ||
      _has(text, words.usageLimits) ||
      _has(text, words.accountWalls);
  return wall && !_has(text, words.rateLimit)
      ? LlmFailure.billing
      : LlmFailure.rateLimit;
}

/// Anthropic, for a model that the plan has only with credit. The others of the
/// account answer.
const String _creditsRequired = 'credits_required';

/// Google counts a model that a plan does not include as a limit of zero, and
/// still says when to try again.
final RegExp _notInPlan = RegExp(
  r'quota exceeded for metric: [^\s,]+, limit: 0\b',
);

LlmFailure _status5xx(String text, String code) {
  if (_has(text, words.invalidParameter)) return LlmFailure.formatError;
  return _overflowInServerError(text) ?? LlmFailure.serverError;
}

LlmFailure? _overflowInServerError(String text) {
  if (_has(text, words.memoryCeiling)) return LlmFailure.overloaded;
  return _has(text, sizes.overflowInServerError)
      ? LlmFailure.contextOverflow
      : null;
}

LlmFailure? _image(String text) {
  if (_has(text, sizes.imageCorrupt)) return LlmFailure.imageCorrupt;
  if (_has(text, sizes.imageTooLarge)) return LlmFailure.imageTooLarge;
  return null;
}

final RegExp _reasoningField = RegExp(
  r'(?<![\w\-/])(?:reasoning_effort|thinking_config|thinking_budget|'
  r'enable_thinking|thinkingconfig|thinkingbudget|reasoning|thinking|think)'
  r'(?![\w\-/])(?!\s+models?\b)',
);
const List<String> _reasoningRefusals = [
  'mandatory',
  'cannot be disabled',
  "can't be disabled",
  'must be enabled',
  'is required',
  'always enabled',
  'cannot be turned off',
  'must be one of',
  'invalid value',
  'unsupported',
  'not supported',
  'does not support',
  "doesn't support",
  'unknown parameter',
  'unknown field',
  'unrecognized',
  'unexpected',
  'not allowed',
  'not permitted',
  // A server that checks the level against its own list.
  'input should be',
];

/// Whether the request was refused because of how it controls reasoning. The
/// remedy is always the same: leave the control out.
bool _rejectsReasoningControl(ProviderError error, String text, String code) {
  if (code == 'invalid_reasoning_effort') return true;
  final param = error.error.str('param') ?? '';
  if (param.startsWith('reasoning') || param.startsWith('thinking')) {
    return true;
  }
  final field = _reasoningField.firstMatch(text);
  if (field == null) return false;
  final near = text.substring(
    (field.start - 128).clamp(0, text.length),
    (field.end + 96).clamp(0, text.length),
  );
  return _has(near, _reasoningRefusals);
}

final RegExp _accountGate = RegExp(
  r'model\b.{0,120}\bis not supported (?:when using|for) this account',
);

/// Whether only the wanted length of the answer is wrong. A message that also
/// names the context window is about both, and a shorter conversation helps.
bool _rejectsOutputLimit(ProviderError error, String text) {
  if (text.contains('context')) return false;
  final param = error.error.str('param') ?? '';
  return _has(text, sizes.outputLimit) ||
      const {
        'max_tokens',
        'max_completion_tokens',
        'max_output_tokens',
      }.contains(param);
}

/// OpenAI counts the messages too. The same code is about the tools or about one
/// message when it names something else.
bool _hasTooManyMessages(ProviderError error, String text, String code) =>
    code == 'array_above_max_length' &&
    (const {'messages', 'input'}.contains(error.error.str('param')) ||
        text.contains("'messages'") ||
        text.contains("'input'"));

LlmFailure _status400(ProviderError error, String text, String code) {
  if (_image(text) case final LlmFailure image) return image;
  if (_has(text, words.modelEntitlement) ||
      _accountGate.hasMatch(text) ||
      error.codes.contains(_creditsRequired)) {
    return LlmFailure.modelEntitlement;
  }
  if (_rejectsReasoningControl(error, text, code)) {
    return LlmFailure.reasoningMandatory;
  }
  if (_has(text, words.malformedToolCall)) return LlmFailure.formatError;
  if (_has(text, sizes.payloadTooLarge) && !_tokens.hasMatch(text)) {
    return LlmFailure.payloadTooLarge;
  }
  if (_has(text, words.regionBlocked)) return LlmFailure.regionBlocked;
  final reasons = [
    for (final detail in error.error.objects('details')) detail.str('reason'),
  ];
  if (_has(text, words.authIn400) || reasons.contains('API_KEY_INVALID')) {
    // An aggregator relaying its own upstream's key problem: ours is fine.
    return error.upstreamProvider == null
        ? LlmFailure.auth
        : LlmFailure.serverError;
  }
  if (sizes.contextOverflowCodes.contains(code) ||
      _hasTooManyMessages(error, text, code)) {
    return LlmFailure.contextOverflow;
  }
  if (_rejectsOutputLimit(error, text) ||
      _has(text, words.invalidParameter) ||
      _has(text, words.invalidRequest)) {
    return LlmFailure.formatError;
  }
  if (_has(text, words.emptyResponse)) return LlmFailure.serverError;
  if (_has(text, words.memoryCeiling)) return LlmFailure.overloaded;
  if (_has(text, sizes.contextOverflow)) return LlmFailure.contextOverflow;
  if (_namesMissingModel(text) || words.modelNotFoundCodes.contains(code)) {
    return LlmFailure.modelNotFound;
  }
  if (_has(text, words.billing) ||
      error.codes.any(words.billingCodes.contains)) {
    return LlmFailure.billing;
  }
  if (_has(text, words.rateLimit)) return LlmFailure.rateLimit;
  return LlmFailure.formatError;
}

final RegExp _quotedModelNotFound = RegExp(
  r'''\bmodel\s+['"`][^'"`]+['"`]\s*,?\s+(?:was\s+)?not\s+found''',
);

bool _namesMissingModel(String text) =>
    _has(text, words.modelNotFound) || _quotedModelNotFound.hasMatch(text);

LlmFailure _byWording(ProviderError error, String text) {
  if (_image(text) case final LlmFailure image) return image;
  if (_has(text, sizes.payloadTooLarge)) return LlmFailure.payloadTooLarge;
  if (_has(text, words.regionBlocked)) return LlmFailure.regionBlocked;
  if (_has(text, words.memoryCeiling)) return LlmFailure.overloaded;
  if (_has(text, words.billing)) return LlmFailure.billing;
  if (_has(text, words.overloaded)) return LlmFailure.overloaded;
  if (_has(text, words.rateLimit)) return LlmFailure.rateLimit;
  if (_has(text, words.emptyResponse)) return LlmFailure.serverError;
  if (_rejectsOutputLimit(error, text)) return LlmFailure.formatError;
  if (_has(text, sizes.contextOverflow)) return LlmFailure.contextOverflow;
  if (_namesMissingModel(text)) return LlmFailure.modelNotFound;
  if (_has(text, words.auth)) return LlmFailure.auth;
  if (_has(text, words.timeout)) return LlmFailure.timeout;
  if (_has(text, words.connection)) return LlmFailure.network;
  if (error.error.str('type') == 'invalid_request_error') {
    return LlmFailure.formatError;
  }
  return LlmFailure.unknown;
}
