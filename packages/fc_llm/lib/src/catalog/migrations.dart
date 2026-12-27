import 'package:meta/meta.dart';

/// A model id that stopped working, or will.
@immutable
final class ModelMigration {
  const ModelMigration(this.replacement, [this.retired]);

  final String replacement;

  /// Day the provider switched the old model off, as `yyyy-mm-dd`. Null when it
  /// still answers: the replacement is then used only after a failure.
  final String? retired;

  bool isDue(DateTime now) {
    final day = retired;
    return day != null && !now.isBefore(DateTime.parse('${day}T00:00:00Z'));
  }
}

/// What replaces [model] at the kind of provider named [profileId], or null.
ModelMigration? migrationOf(String profileId, String model) =>
    _migrations[profileId]?[model];

const String _never = '2020-01-01';

const Map<String, Map<String, ModelMigration>> _migrations = {
  'openai': {
    'gpt-4.1': ModelMigration('gpt-6.2-sol', '2027-01-14'),
    'gpt-4.1-mini': ModelMigration('gpt-6-luna'),
    'gpt-4.1-nano': ModelMigration('gpt-6-luna'),
    'gpt-4o': ModelMigration('gpt-6.2-sol', '2027-01-14'),
    'gpt-4o-mini': ModelMigration('gpt-6-luna'),
    'o4-mini': ModelMigration('gpt-6.1-terra', '2026-10-23'),
  },
  'anthropic': {
    // Shipped as a default by mistake; no such model was ever released.
    'claude-sonnet-4-5-20250514': ModelMigration('claude-sonnet-5-6', _never),
    'claude-sonnet-4-5': ModelMigration('claude-sonnet-5-6', '2026-11-30'),
    'claude-sonnet-4-5-20250929': ModelMigration(
      'claude-sonnet-5-6',
      '2026-11-30',
    ),
    'claude-haiku-4-5': ModelMigration('claude-haiku-5-5'),
    'claude-haiku-4-5-20251001': ModelMigration('claude-haiku-5-5'),
    'claude-sonnet-4-6': ModelMigration('claude-sonnet-5-6'),
    'claude-opus-4-5': ModelMigration('claude-opus-5-6'),
    'claude-opus-4-6': ModelMigration('claude-opus-5-6'),
  },
  'bedrock': {
    'anthropic.claude-opus-4-5-20251101-v1:0': ModelMigration(
      'global.anthropic.claude-opus-5-6',
    ),
    'us.anthropic.claude-opus-4-5-20251101-v1:0': ModelMigration(
      'global.anthropic.claude-opus-5-6',
    ),
    'global.anthropic.claude-opus-4-5-20251101-v1:0': ModelMigration(
      'global.anthropic.claude-opus-5-6',
    ),
    'anthropic.claude-sonnet-4-5-20250929-v1:0': ModelMigration(
      'global.anthropic.claude-sonnet-5-6',
    ),
    'us.anthropic.claude-sonnet-4-5-20250929-v1:0': ModelMigration(
      'global.anthropic.claude-sonnet-5-6',
    ),
    'global.anthropic.claude-sonnet-4-5-20250929-v1:0': ModelMigration(
      'global.anthropic.claude-sonnet-5-6',
    ),
  },
  'xai': {
    'grok-4-1-fast-non-reasoning': ModelMigration('grok-4.3', '2026-05-15'),
    'grok-4-1-fast-reasoning': ModelMigration('grok-4.3'),
    'grok-4.20-0309-non-reasoning': ModelMigration('grok-4.7'),
  },
  'gemini': {
    'gemini-2.0-flash': ModelMigration('gemini-3.8-flash', '2026-06-01'),
    // Google still answers these ids, with another model.
    'gemini-2.5-flash': ModelMigration('gemini-3.8-flash', '2026-12-01'),
    'gemini-2.5-pro': ModelMigration('gemini-3.8-flash', '2026-12-01'),
    'gemini-3.1-flash-lite-preview': ModelMigration(
      'gemini-3.5-flash-lite',
      '2026-05-25',
    ),
    'gemini-3-flash-preview': ModelMigration('gemini-3.8-flash'),
    'gemini-3.1-pro-preview': ModelMigration('gemini-4-neon'),
    'gemini-3.1-pro-preview-customtools': ModelMigration('gemini-4-neon'),
  },
  'deepseek': {
    'deepseek-chat': ModelMigration('deepseek-flash'),
    'deepseek-reasoner': ModelMigration('deepseek-v4-pro'),
  },
  'groq': {
    'llama-3.3-70b-versatile': ModelMigration(
      'openai/gpt-oss-120b',
      '2026-08-16',
    ),
    'llama-3.1-8b-instant': ModelMigration('openai/gpt-oss-20b', '2026-08-16'),
  },
  'ollama-cloud': {
    'qwen3.5:35b': ModelMigration('deepseek-v4.1-flash'),
    'deepseek-v3.2': ModelMigration('deepseek-v4.1-flash'),
    'devstral-2:123b': ModelMigration('glm-5.4'),
    'qwen3-coder-next': ModelMigration('glm-5.4'),
    'gemini-3-flash-preview': ModelMigration('deepseek-v4.1-flash'),
  },
  'mistral': {
    'codestral-latest': ModelMigration('mistral-large-4', '2026-12-31'),
    'mistral-medium-latest': ModelMigration('mistral-large-4', '2027-04-30'),
  },
};
