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

/// How long [modelId] may be silent before the connection counts as dead.
Duration silenceLimit(String modelId) {
  var name = modelId.toLowerCase();
  name = name.substring(name.lastIndexOf('/') + 1);
  final vendor = name.lastIndexOf('anthropic.');
  if (vendor >= 0) name = name.substring(vendor + 'anthropic.'.length);
  for (final (_, pattern, limit) in _rules) {
    if (pattern.hasMatch(name)) return limit;
  }
  return _normal;
}
