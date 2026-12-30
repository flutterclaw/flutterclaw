import 'model_table.dart';

/// Who made the model [id], as a provider with models of many makers writes it:
/// `anthropic/claude-…` at OpenRouter, `global.anthropic.claude-…` at Bedrock.
/// Null where the id does not say it.
String? makerOf(String id) {
  // OpenRouter marks names that always mean the newest model with a tilde.
  final bare = bareModelId(id).replaceFirst(RegExp('^~'), '');
  final slash = bare.indexOf('/');
  if (slash > 0) return bare.substring(0, slash).toLowerCase();
  return _byDot.firstMatch(bare)?[1];
}

/// Bedrock: the maker in letters, then a dot, then the model. A dot between
/// digits belongs to a version.
final RegExp _byDot = RegExp(
  r'^(?:[a-z]{2}\.)?([a-z][a-z0-9]*[a-z])\.(?=[a-z])',
);

/// The name of a [maker] of [makerOf] for people. One that is not known is
/// written as in its id, with spaces and capital letters.
String makerName(String maker) =>
    _names[maker] ??
    maker
        .split(RegExp('[-_ ]+'))
        .where((word) => word.isNotEmpty)
        .map(
          (word) => word.length <= 2
              ? word.toUpperCase()
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');

const Map<String, String> _names = {
  'aion-labs': 'AionLabs',
  'anthropic': 'Anthropic',
  'bytedance-seed': 'ByteDance',
  'bytedance': 'ByteDance',
  'deepseek': 'DeepSeek',
  'google': 'Google',
  'ibm-granite': 'IBM',
  'inclusionai': 'inclusionAI',
  'liquid': 'Liquid AI',
  'meta': 'Meta',
  'meta-llama': 'Meta',
  'minimax': 'MiniMax',
  'mistral': 'Mistral',
  'mistralai': 'Mistral',
  'moonshotai': 'Moonshot AI',
  'nousresearch': 'Nous Research',
  'nvidia': 'NVIDIA',
  'openai': 'OpenAI',
  'openrouter': 'OpenRouter',
  'stepfun': 'StepFun',
  'x-ai': 'xAI',
  'xai': 'xAI',
  'z-ai': 'Z.ai',
  'zai': 'Z.ai',
};

/// The name in a list of OpenRouter, "Anthropic: Claude Opus 5.6", without the
/// maker, whom the [id] names already.
String nameWithoutMaker(String id, String name) {
  if (!id.contains('/')) return name;
  final colon = name.indexOf(': ');
  return colon <= 0 || colon > 30 ? name : name.substring(colon + 2).trim();
}

/// A name for people made from the [id] of a model that no catalog names:
/// `gpt-image-2.6-flare` is "GPT Image 2.6 Flare". Nothing is added that the id
/// does not say.
String readableName(String id) =>
    bareModelId(id)
        .split('/')
        .last
        .split(RegExp('[-_ ]+'))
        .where((word) => word.isNotEmpty && word != 'latest')
        .map(
          (word) => _short.contains(word.toLowerCase())
              ? word.toUpperCase()
              : RegExp(r'^v\d').hasMatch(word)
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');

const Set<String> _short = {'gpt', 'sdxl', 'sd', 'xl', 'hd', 'tts', 'asr'};
