/// Wordings for requests that are too large, or have media that cannot be read,
/// in lower case. See `error_patterns.dart`.
library;

const List<String> payloadTooLarge = [
  'request entity too large',
  'payload too large',
  'request_too_large',
  'request exceeds the maximum size',
  'request size exceeds',
  'request body too large',
  'request body is too large',
  'request body exceeds',
  'decoded body exceeds',
  'payload is too large',
  'payload size exceeds',
  'the message size',
  'make sure your payload is below',
];

const List<String> imageTooLarge = [
  'image exceeds',
  'image too large',
  'image_too_large',
  'image size exceeds',
  'image dimensions exceed',
  'dimensions exceed max allowed size',
  'max allowed size: 8000',
  'media exceeds',
  'media too large',
  'patches after processing',
  'streamreadconstraints.getmaxstringlength',
];

const List<String> imageCorrupt = [
  'invalid png image',
  'invalid jpeg image',
  'could not process image',
  'base64 string of provided image cannot be decoded',
  'does not contain a valid jpg, png, webp, or ico image',
];

const List<String> tokenOverflow = [
  '`inputs` tokens + `max_new_tokens`',
  '`inputs` must have less than',
];

const List<String> contextOverflow = [
  'context length',
  'context size',
  'context_length_exceeded',
  'maximum context',
  'token limit',
  'too many tokens',
  'reduce the length',
  'exceeds the limit',
  'context window',
  'prompt is too long',
  'prompt exceeds max length',
  'max_tokens',
  'maximum number of tokens',
  'max_model_len',
  'prompt length',
  'input is too long',
  'maximum model length',
  'truncating input',
  'slot context',
  'n_ctx_slot',
  '超过最大长度',
  '上下文长度',
  'tokens in request more than max tokens allowed',
  'max input token',
  'input token',
  'exceeds the maximum number of input tokens',
  'maximum allowed input length',
  'exceeds maximum input length',
  ...tokenOverflow,
  'range of input length should be',
  'configured input limit',
  'must be less than max_seq_len',
];

/// The request asks for a longer answer than the model can write. A shorter
/// conversation would not change that.
const List<String> outputLimit = [
  'maximum allowed number of output tokens',
  'maximum output tokens',
  'output limit',
  'range of max_tokens should be',
  'max_tokens is too large',
  'max_completion_tokens is too large',
  'max_tokens is limited to',
  'max_completion_tokens is limited to',
];

/// Limits per minute that are smaller than this one request. Waiting does not
/// help; a shorter conversation does.
const List<String> requestAboveRate = [
  'tokens must be reduced in order to run',
];

const Set<String> contextOverflowCodes = {
  'context_length_exceeded',
  'context_window_exceeded',
};

/// Overflow wordings safe to trust in a server error.
const List<String> overflowInServerError = [
  'context length',
  'available context size',
  'maximum context',
  'context window',
  'prompt is too long',
  'input is too long',
  'exceeds the maximum number of input tokens',
  'maximum model length',
  'n_ctx_slot',
];
