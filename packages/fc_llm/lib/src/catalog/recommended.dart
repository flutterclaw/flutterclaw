/// What a recommended model is recommended for.
enum ModelRole {
  /// The best choice for an agent.
  best,

  /// The most capable one of its provider, which costs the most.
  strongest,

  /// Answers quickly and costs less than the best one.
  fast,
}

/// For each kind of provider: the best choice for an agent, then the most
/// capable model, then a fast one. [rolesOf] says which is which where there are
/// more or fewer than three.
const Map<String, List<String>> recommendedModels = {
  'openrouter': [
    'z-ai/glm-5.3',
    'anthropic/claude-opus-5.6',
    'z-ai/glm-5.3-flash',
    'anthropic/claude-sonnet-5.6',
    'openai/gpt-6.2-sol',
    'google/gemini-3.8-flash',
  ],
  'nous': [
    'z-ai/glm-5.3',
    'anthropic/claude-opus-5.6',
    'z-ai/glm-5.3-flash',
    'anthropic/claude-sonnet-5.6',
    'openai/gpt-6.2-sol',
    'google/gemini-3.8-flash',
  ],
  'anthropic': ['claude-sonnet-5-6', 'claude-opus-5-6', 'claude-haiku-5-5'],
  'openai': ['gpt-6.2-sol', 'gpt-6.3-astra', 'gpt-6-luna'],
  'gemini': ['gemini-3.8-flash', 'gemini-4-neon', 'gemini-3.5-flash-lite'],
  'xai': ['grok-4.7', 'grok-4.3'],
  'deepseek': ['deepseek-flash', 'deepseek-v4-pro'],
  'groq': ['openai/gpt-oss-120b', 'openai/gpt-oss-20b'],
  'mistral': ['mistral-large-4', 'mistral-small-latest'],
  'ollama-cloud': ['deepseek-v4.1-flash', 'glm-5.4', 'gpt-oss:20b'],
  'opencode-go': ['glm-5.3', 'kimi-k3', 'deepseek-v4.1-flash'],
  'bedrock': [
    'global.anthropic.claude-sonnet-5-6',
    'global.anthropic.claude-opus-5-6',
    'global.anthropic.claude-haiku-5-5',
  ],
};

const Set<String> _strongest = {
  'anthropic/claude-opus-5.6',
  'claude-opus-5-6',
  'gpt-6.3-astra',
  'gemini-4-neon',
  'deepseek-v4-pro',
  'glm-5.4',
  'global.anthropic.claude-opus-5-6',
};

const Set<String> _fast = {
  'z-ai/glm-5.3-flash',
  'claude-haiku-5-5',
  'gpt-6-luna',
  'gemini-3.5-flash-lite',
  'grok-4.3',
  'openai/gpt-oss-20b',
  'mistral-small-latest',
  'gpt-oss:20b',
  'global.anthropic.claude-haiku-5-5',
};

/// The recommended models of [provider] that have a role, in the order of
/// [recommendedModels]. A ChatGPT plan has those of OpenAI. Whether the account
/// has them now, only its own list knows.
Map<String, ModelRole> rolesOf(String provider) {
  final kind = const {'chatgpt': 'openai', 'google': 'gemini'}[provider];
  final models = recommendedModels[kind ?? provider] ?? const <String>[];
  return {
    for (final (index, model) in models.indexed)
      if (index == 0)
        model: ModelRole.best
      else if (_strongest.contains(model))
        model: ModelRole.strongest
      else if (_fast.contains(model))
        model: ModelRole.fast,
  };
}
