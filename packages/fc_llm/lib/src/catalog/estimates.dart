import '../model/model_info.dart';
import '../model/request.dart';

/// Context windows by the beginning of a model name, longest match first.
/// Values are the smallest of each family: guessing too much makes requests
/// fail, guessing too little only compacts a conversation early.
const List<(String, int)> _windows = [
  ('claude-', 200000),
  ('gpt-6', 400000),
  ('gpt-5', 272000),
  ('gpt-4.1', 1000000),
  ('gpt-4', 128000),
  ('gpt-oss', 131072),
  ('gemini-', 1000000),
  ('grok-4', 256000),
  ('grok-', 131072),
  ('deepseek-', 128000),
  ('glm-', 128000),
  ('kimi-', 131072),
  ('minimax-', 192000),
  ('qwen3', 131072),
  ('llama-3', 128000),
  ('mistral-', 128000),
  ('hermes-4', 128000),
];

const int _hosted = 128000;

/// Local servers load models with small windows to save memory, whatever the
/// models were trained for.
const int localWindow = 32768;

/// What [trained] says about the window a local server loads. It is only a
/// limit: the server loads less where memory is short, and may cut longer
/// requests without a word.
int? windowIfTrainedFor(int? trained) =>
    trained != null && trained <= localWindow ? trained : null;

/// A cautious description of a model nobody knows.
ModelInfo estimateModel(ModelRef ref, {required bool isLocal}) {
  final name = ref.model.toLowerCase();
  final tail = name.substring(name.lastIndexOf(RegExp('[/.]')) + 1);
  final known = [
    for (final (prefix, window) in _windows)
      if (name.startsWith(prefix) || tail.startsWith(prefix)) window,
  ].firstOrNull;
  return ModelInfo(
    ref: ref,
    contextWindow: isLocal ? localWindow : known ?? _hosted,
    isEstimate: true,
  );
}

/// Whether the model [id] thinks as much as it can when nobody says anything,
/// by its name, for the providers that do not tell. These are slow and dear
/// without a level. Only what their makers or OpenRouter publish belongs here.
bool thinksMostByItself(String id) => _deepThinkers.hasMatch(id.toLowerCase());

final RegExp _deepThinkers = RegExp(
  r'(?:^|[/.-])(?:glm-5[.p-][3-9](?!\d)|kimi-k3(?![a-z\d])|minimax-m4(?!\d))|'
  r'(?:^|/)beam(?:$|[:]|-1|-contributor)',
);
