import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import '../model/model_info.dart';
import '../model/request.dart';

/// Model data as text, one line per model:
///
/// ```text
/// @openai
/// gpt-6.2-sol|GPT-6.2 Sol|1050000|128000|lmhxM|t|ip|2|10|0.1|2.5
/// ```
///
/// The columns are id, name, context window, output limit, efforts, flags,
/// inputs besides text, and the prices for input, output, cache reads and
/// cache writes. The form keeps a thousand models small enough to ship as
/// source code, and it is parsed one provider at a time.
final class ModelTable {
  ModelTable(String text) : _sections = _split(text);

  static final ModelTable empty = ModelTable('');

  final Map<String, List<String>> _sections;
  final Map<String, Map<String, ModelInfo>> _parsed = {};

  bool get isEmpty => _sections.isEmpty;

  Iterable<String> get providers => _sections.keys;

  /// Models of [provider], best first, keyed by id.
  Map<String, ModelInfo> of(String provider) =>
      _parsed[provider] ??= _parse(provider);

  Map<String, ModelInfo> _parse(String provider) {
    final models = <String, ModelInfo>{};
    for (final line in _sections[provider] ?? const <String>[]) {
      final info = _decode(provider, line);
      if (info != null) models[info.ref.model] = info;
    }
    return models;
  }

  static Map<String, List<String>> _split(String text) {
    final sections = <String, List<String>>{};
    List<String>? current;
    for (final line in text.split('\n')) {
      if (line.startsWith('@')) {
        current = sections[line.substring(1).trim()] = [];
      } else if (line.isNotEmpty) {
        current?.add(line);
      }
    }
    return sections;
  }
}

const String _effortLetters = 'nilmhxM';
const Map<String, String> _inputLetters = {
  'i': 'image',
  'a': 'audio',
  'v': 'video',
  'p': 'pdf',
};

/// Flags: `t` without temperature, `x` without tools, `e` for a context window
/// that is only an estimate, `c` for one whose provider says that it trains on
/// chats. The last cell is left out for a model whose own level is not known.
ModelInfo? _decode(String provider, String line) {
  final cells = line.split('|');
  if (cells.length < 11) return null;
  final context = int.tryParse(cells[2]);
  if (context == null || context <= 0) return null;
  final input = double.tryParse(cells[7]);
  final output = double.tryParse(cells[8]);
  return ModelInfo(
    ref: ModelRef(provider, cells[0]),
    name: cells[1].isEmpty ? null : cells[1],
    contextWindow: context,
    maxOutput: int.tryParse(cells[3]),
    efforts: _effortsIn(cells[4]),
    defaultEffort: cells.length > 11 ? _effortsIn(cells[11]).firstOrNull : null,
    supportsTemperature: !cells[5].contains('t'),
    supportsTools: !cells[5].contains('x'),
    isEstimate: cells[5].contains('e'),
    isSaidToTrain: cells[5].contains('c'),
    inputs: {
      'text',
      for (final letter in cells[6].split('')) ?_inputLetters[letter],
    },
    price: input == null || output == null
        ? null
        : ModelPrice(
            input: input,
            output: output,
            cacheRead: double.tryParse(cells[9]),
            cacheWrite: double.tryParse(cells[10]),
          ),
  );
}

List<ReasoningEffort> _effortsIn(String cell) => [
  for (final letter in cell.split(''))
    if (_effortLetters.contains(letter))
      ReasoningEffort.values[_effortLetters.indexOf(letter)],
];

/// Writes one line of a [ModelTable].
String encodeModel(ModelInfo model) {
  final price = model.price;
  return [
    model.ref.model,
    (model.name ?? '').replaceAll(RegExp(r'[|\n\r]'), ' '),
    model.contextWindow,
    model.maxOutput ?? '',
    [
      for (final effort in {
        ...model.efforts,
      }.toList()..sort((a, b) => a.index - b.index))
        _effortLetters[effort.index],
    ].join(),
    [
      if (!model.supportsTemperature) 't',
      if (!model.supportsTools) 'x',
      if (model.isEstimate) 'e',
      if (model.isSaidToTrain) 'c',
    ].join(),
    [
      for (final MapEntry(key: letter, value: input) in _inputLetters.entries)
        if (model.inputs.contains(input)) letter,
    ].join(),
    _price(price?.input),
    _price(price?.output),
    _price(price?.cacheRead),
    _price(price?.cacheWrite),
    if (model.defaultEffort case final effort?) _effortLetters[effort.index],
  ].join('|');
}

String _price(double? value) {
  if (value == null) return '';
  final text = value.toStringAsFixed(4);
  return text.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// Writes a whole table; the models keep their order.
String encodeTable(Map<String, List<ModelInfo>> models) => [
  for (final MapEntry(key: provider, value: list) in models.entries) ...[
    '@$provider',
    for (final model in list) encodeModel(model),
  ],
  '',
].join('\n');

/// Reads the effort names providers and catalogs use.
@internal
List<ReasoningEffort> parseEfforts(Iterable<Object?> names) => [
  for (final name in names.whereType<String>())
    ?ReasoningEffort.values.asNameMap()[name],
]..sort((a, b) => a.index - b.index);

/// Whether an id names a model that writes text. Provider lists mix in models
/// for speech, images, embeddings and moderation.
bool writesText(String id) => !_otherPurpose.hasMatch(id.toLowerCase());

final RegExp _otherPurpose = RegExp(
  r'embed|tts|whisper|transcri|dall-e|(?:gpt|chatgpt)-image|moderation|'
  r'realtime|-live|sora|veo-|imagen|lyria|rerank|(?:^|/)ocr|-ocr|aqa|'
  r'native-audio|-image(?:-|$)|guard|orpheus|davinci|babbage|computer-use',
);

/// Removes what aggregators and clouds add around a model id.
String bareModelId(String id) {
  var bare = id.startsWith('models/') ? id.substring(7) : id;
  final arn = bare.lastIndexOf(
    RegExp('(?:inference-profile|foundation-model)/'),
  );
  if (arn >= 0) bare = bare.substring(bare.indexOf('/', arn) + 1);
  return bare
      .replaceFirst(RegExp(r'^(?:global|us|eu|apac|jp|au|ca|us-gov)\.'), '')
      .replaceFirst(RegExp(r':(?:free|nitro|floor|online|exacto|beta)$'), '');
}

/// Ignores entries that are not objects.
List<JsonMap> modelEntries(JsonMap json) => [
  for (final key in const ['data', 'models'])
    if (json[key] is List<Object?>) ...json.objects(key),
];
