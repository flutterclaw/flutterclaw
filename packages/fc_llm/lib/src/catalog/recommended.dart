/// For each kind of provider: the best choice for an agent, then the most
/// capable model, then a fast one.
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
  'bedrock': [
    'global.anthropic.claude-sonnet-5-6',
    'global.anthropic.claude-opus-5-6',
    'global.anthropic.claude-haiku-5-5',
  ],
};
