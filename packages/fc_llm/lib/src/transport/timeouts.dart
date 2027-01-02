import '../model/request.dart';
import '../provider/provider.dart';

/// Models that stay silent for long while they think, by the seconds of
/// silence that still are normal. Values from Hermes.
const Map<int, List<String>> _patience = {
  600: [
    'nemotron-3-ultra',
    'nemotron-3-super',
    'deepseek-r1',
    'deepseek-reasoner',
    'deepseek-flash',
    'deepseek-v4-flash',
    'deepseek-v4.1-flash',
    'deepseek-v4-pro',
    'o1',
    'o3',
    'gpt-5.6',
    'gpt-6',
    'gpt-6.1',
    'gpt-6.2',
    'gpt-6.3',
    'claude-fable',
    'claude-mythos',
    'gemini-4',
    'gemini-helium',
  ],
  300: [
    'nemotron-3-nano',
    'qwq-32b',
    'o3-mini',
    'o4-mini',
    'grok-4-fast-reasoning',
    'grok-4.20-reasoning',
    'grok-4.5',
    'grok-4.6',
    'grok-4.7',
    'ox-alpha',
    'inkling',
    'minimax-m2',
  ],
  240: ['claude-opus-4', 'claude-opus-5'],
};

const Duration _normal = Duration(seconds: 180);

final List<(int, RegExp, Duration)> _rules = [
  for (final MapEntry(key: seconds, value: names) in _patience.entries)
    for (final name in names)
      (
        name.length,
        RegExp('^${RegExp.escape(name)}(?:\$|[-._:])'),
        Duration(seconds: seconds),
      ),
]..sort((a, b) => b.$1 - a.$1);

/// How long a server of one's own may take for the beginning of an answer. It
/// loads the model first and reads the chat at the speed of a home computer.
const Duration ownServerLimit = Duration(minutes: 15);

/// How long a server of one's own is silent before somebody looks whether the
/// computer is still there. It may have gone to sleep.
const Duration ownServerCheck = Duration(minutes: 3);

/// How long [modelId] may be silent before the connection counts as dead. A
/// request of many [tokens] takes longer to read.
Duration silenceLimit(String modelId, {int tokens = 0}) {
  final usual = _usualLimit(modelId);
  final least = Duration(
    seconds: switch (tokens) {
      > 100000 => 300,
      > 50000 => 240,
      _ => 0,
    },
  );
  return usual > least ? usual : least;
}

/// How long the first event of an answer may take, when that is less than
/// [silence]. The Responses API reports at once that it has begun, so that a
/// connection which does not is dead, and a new one helps at once. Everybody
/// else sends the first event only with the answer.
Duration firstEventLimit(
  ProviderConfig provider,
  Duration silence, {
  required int tokens,
  ReasoningEffort? effort,
}) {
  if (provider.wire != WireFormat.openAiResponses ||
      provider.isLocal ||
      provider.isCustom) {
    return silence;
  }
  final limit = Duration(
    seconds: switch (effort) {
      ReasoningEffort.high ||
      ReasoningEffort.xhigh ||
      ReasoningEffort.max => 300,
      _ => tokens > 100000 ? 180 : 120,
    },
  );
  return limit < silence ? limit : silence;
}

Duration _usualLimit(String modelId) {
  var name = modelId.toLowerCase();
  name = name.substring(name.lastIndexOf('/') + 1);
  final vendor = name.lastIndexOf('anthropic.');
  if (vendor >= 0) name = name.substring(vendor + 'anthropic.'.length);
  for (final (_, pattern, limit) in _rules) {
    if (pattern.hasMatch(name)) return limit;
  }
  return _normal;
}
