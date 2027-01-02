import 'package:meta/meta.dart';

import 'provider.dart';

/// How a chat-completions server wants to be told how much to think.
enum ReasoningStyle {
  /// The server rejects or ignores every known field.
  none,

  /// `reasoning_effort` at the top level.
  effort,

  /// `reasoning: {effort}` or `reasoning: {enabled: false}`.
  openRouter,

  /// `reasoning: {enabled, effort}`.
  nous,

  /// `thinking: {type}` next to `reasoning_effort`.
  deepSeek,
}

/// In which fields a chat-completions server reads the thoughts of earlier
/// answers. Without them a model has forgotten after every tool call why it made
/// it, and some refuse to go on.
enum ReasoningReplay {
  /// It knows none, and may refuse one.
  none,

  /// `reasoning_content`, which nearly everybody reads.
  content,

  /// `reasoning`, as Ollama calls it.
  reasoning,

  /// Both names. What runs at home is one of many programs, and none of them
  /// minds the other name. Servers of companies can refuse the two together.
  anyName,

  /// OpenRouter's `reasoning_details`, as they came.
  details,
}

/// How requests of one conversation are kept on the machine that holds its
/// prompt cache.
enum CacheAffinity {
  none,
  promptCacheKey,
  sessionId,
  grokHeader,

  /// The `x-opencode-session` header, without which OpenCode Go refuses.
  openCodeHeader,
}

/// How a chat-completions server wants to be sent a PDF file.
enum DocumentStyle {
  /// It has no part for them.
  none,

  /// `{type: file, file: {filename, file_data}}`.
  file,

  /// Mistral's `{type: document_url, document_url, document_name}`.
  url,
}

/// How a chat-completions server wants to be sent sound.
enum AudioStyle {
  /// `input_audio: {data, format}`.
  format,

  /// Mistral's `input_audio`, which is the base64 text itself.
  plain,
}

/// Sound OpenAI's own chat completions take, and so most that imitate them.
const Set<String> _basicAudio = {'audio/wav', 'audio/mpeg', 'audio/mp3'};

const Set<String> _allAudio = {
  ..._basicAudio,
  'audio/ogg',
  'audio/opus',
  'audio/flac',
  'audio/aac',
  'audio/aiff',
  'audio/mp4',
  'audio/m4a',
  'audio/x-m4a',
  'audio/webm',
};

/// How to check a key without paying for an answer.
enum KeyCheck {
  /// `GET /models`, which needs a key.
  models,

  /// OpenRouter's `GET /key`.
  openRouterKey,

  /// The model list is public, so a one-token answer is the only proof.
  generate,
}

/// The habits of one provider that its wire format does not settle.
@immutable
final class ProviderProfile {
  const ProviderProfile({
    required this.id,
    this.hosts = const [],
    this.reasoning = ReasoningStyle.effort,
    this.replay = ReasoningReplay.content,
    this.affinity = CacheAffinity.none,
    this.keyCheck = KeyCheck.models,
    this.headers = const {},
    this.maxTokensField = 'max_tokens',
    this.sendsStreamOptions = true,
    this.marksCache = false,
    this.keepsQwenHourCache = false,
    this.takesMediaInToolResults = false,
    this.shortToolIds = false,
    this.documents = DocumentStyle.none,
    this.audioStyle = AudioStyle.format,
    this.audio = _basicAudio,
    this.reservedToolNames = const {},
  });

  final String id;

  /// Host names, without a port, that this profile recognises. Subdomains
  /// match too.
  final List<String> hosts;
  final ReasoningStyle reasoning;
  final ReasoningReplay replay;
  final CacheAffinity affinity;
  final KeyCheck keyCheck;

  /// Sent with every request, and only to this provider.
  final Map<String, String> headers;
  final String maxTokensField;

  /// Whether usage has to be asked for with `stream_options`.
  final bool sendsStreamOptions;

  /// Honours `cache_control` for the models that need explicit markers.
  final bool marksCache;

  /// Qwen caches for an hour here; elsewhere only for five minutes.
  final bool keepsQwenHourCache;

  /// Accepts content parts in tool messages. The others get media in a user
  /// message that follows.
  final bool takesMediaInToolResults;

  /// Tool call ids must be exactly nine letters or digits.
  final bool shortToolIds;

  final DocumentStyle documents;
  final AudioStyle audioStyle;

  /// MIME types of sound that chat completions of this provider take, for models
  /// that hear.
  final Set<String> audio;

  /// Names the provider keeps for its own tools; ours are renamed on the wire.
  final Set<String> reservedToolNames;

  /// Whether [host], in lower case, belongs to this provider.
  bool owns(String host) =>
      hosts.any((known) => host == known || host.endsWith('.$known'));
}

const List<ProviderProfile> _profiles = [
  ProviderProfile(
    id: 'openrouter',
    hosts: ['openrouter.ai'],
    reasoning: ReasoningStyle.openRouter,
    replay: ReasoningReplay.details,
    affinity: CacheAffinity.sessionId,
    keyCheck: KeyCheck.openRouterKey,
    headers: {
      'HTTP-Referer': 'https://flutterclaw.ai',
      'X-Title': 'FlutterClaw',
    },
    marksCache: true,
    documents: DocumentStyle.file,
    audio: _allAudio,
  ),
  ProviderProfile(
    id: 'nous',
    hosts: ['nousresearch.com'],
    reasoning: ReasoningStyle.nous,
    replay: ReasoningReplay.details,
    affinity: CacheAffinity.sessionId,
    keyCheck: KeyCheck.generate,
    marksCache: true,
    keepsQwenHourCache: true,
    documents: DocumentStyle.file,
    audio: _allAudio,
  ),
  ProviderProfile(
    id: 'opencode-go',
    hosts: ['opencode.ai'],
    affinity: CacheAffinity.openCodeHeader,
    // The list of models can be read without a key.
    keyCheck: KeyCheck.generate,
    headers: {'user-agent': 'FlutterClaw'},
  ),
  ProviderProfile(id: 'anthropic', hosts: ['anthropic.com']),
  ProviderProfile(
    id: 'openai',
    hosts: ['api.openai.com'],
    replay: ReasoningReplay.none,
    affinity: CacheAffinity.promptCacheKey,
    maxTokensField: 'max_completion_tokens',
    documents: DocumentStyle.file,
    reservedToolNames: {'tool_search'},
  ),
  ProviderProfile(
    id: 'xai',
    hosts: ['x.ai'],
    affinity: CacheAffinity.grokHeader,
    reservedToolNames: {'tool_search', 'web_search'},
  ),
  ProviderProfile(id: 'gemini', hosts: ['generativelanguage.googleapis.com']),
  ProviderProfile(
    id: 'bedrock',
    hosts: ['amazonaws.com'],
    keyCheck: KeyCheck.generate,
  ),
  ProviderProfile(
    id: 'deepseek',
    hosts: ['api.deepseek.com'],
    reasoning: ReasoningStyle.deepSeek,
  ),
  ProviderProfile(
    id: 'groq',
    hosts: ['api.groq.com'],
    replay: ReasoningReplay.none,
  ),
  ProviderProfile(
    id: 'mistral',
    hosts: ['api.mistral.ai'],
    replay: ReasoningReplay.none,
    sendsStreamOptions: false,
    takesMediaInToolResults: true,
    shortToolIds: true,
    documents: DocumentStyle.url,
    audioStyle: AudioStyle.plain,
    audio: _allAudio,
  ),
  ProviderProfile(
    id: 'ollama-cloud',
    hosts: ['ollama.com'],
    replay: ReasoningReplay.reasoning,
    keyCheck: KeyCheck.generate,
  ),
  ProviderProfile(id: 'ollama'),
  ProviderProfile(id: 'phone'),
  ProviderProfile(id: 'downloaded'),
];

const ProviderProfile _custom = ProviderProfile(
  id: 'custom',
  documents: DocumentStyle.file,
  audio: _allAudio,
);

/// Finds the habits of [provider] by the host it talks to. The id decides only
/// when the host says nothing, as with a proxy or a server at home.
ProviderProfile profileOf(ProviderConfig provider) {
  final host = provider.baseUrl.host.toLowerCase();
  for (final profile in _profiles) {
    if (profile.owns(host)) return profile;
  }
  if (provider.isCustom) return _custom;
  final id = _aliases[provider.id] ?? provider.id;
  for (final profile in _profiles) {
    if (profile.id == id) return profile;
  }
  return _custom;
}

/// Provider ids that behave like another one.
const Map<String, String> _aliases = {
  'chatgpt': 'openai',
  'google': 'gemini',
  'nous-portal': 'nous',
};
