import '../model/live.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../transport/gemini.dart';

/// How a model is told what was said before the call.
enum LivePast {
  /// It takes no turns of its own from outside, so the conversation is written
  /// into one message.
  notes,

  /// As turns, which are added without an answer.
  turns,

  /// As turns that are announced in the setup and come before anything else.
  /// Later ones would be answered.
  announced,
}

/// What differs between the models of the Live API.
final class LiveTraits {
  const LiveTraits({
    required this.name,
    this.past = LivePast.turns,
    this.waitsWhenAsked = true,
    this.takesLanguage = true,
    this.takesNotes = true,
    this.words = const ModelPrice(input: 0.75, output: 4.5),
    this.sound = const ModelPrice(input: 3, output: 12),
  });

  final String name;
  final LivePast past;

  /// It goes on talking while a tool runs, unless the tool is declared as one
  /// to wait for. The others always wait and refuse such a declaration.
  final bool waitsWhenAsked;
  final bool takesLanguage;

  /// Whether text can be added in the middle of a call without an answer.
  final bool takesNotes;

  /// Prices of words and of sound.
  final ModelPrice words;
  final ModelPrice sound;
}

/// Lists of models leave out those that do not chat, so the few that hold calls
/// are listed with what their provider documents, best first.
const Map<String, LiveTraits> _gemini = {
  'gemini-live-1': LiveTraits(name: 'Gemini Live 1', past: LivePast.notes),
  'gemini-4-live': LiveTraits(name: 'Gemini 4 Live'),
  'gemini-3.8-live': LiveTraits(
    name: 'Gemini 3.8 Live',
    past: LivePast.announced,
  ),
  'gemini-3.1-flash-live-preview': LiveTraits(
    name: 'Gemini 3.1 Flash Live',
    past: LivePast.announced,
    waitsWhenAsked: false,
    takesNotes: false,
  ),
  'gemini-2.5-flash-native-audio-preview-12-2025': LiveTraits(
    name: 'Gemini 2.5 Flash Native Audio',
    waitsWhenAsked: false,
    takesLanguage: false,
    words: ModelPrice(input: 0.5, output: 2),
  ),
};

/// All of these models have them. The newer ones have thousands more, which
/// are found by trying and not from a list.
const List<String> _voices = [
  'Achernar',
  'Achird',
  'Algenib',
  'Algieba',
  'Alnilam',
  'Aoede',
  'Autonoe',
  'Callirrhoe',
  'Charon',
  'Despina',
  'Enceladus',
  'Erinome',
  'Fenrir',
  'Gacrux',
  'Iapetus',
  'Kore',
  'Laomedeia',
  'Leda',
  'Orus',
  'Puck',
  'Pulcherrima',
  'Rasalgethi',
  'Sadachbia',
  'Sadaltager',
  'Schedar',
  'Sulafat',
  'Umbriel',
  'Vindemiatrix',
  'Zephyr',
  'Zubenelgenubi',
];

bool _hasCalls(ProviderConfig provider) => profileOf(provider).id == 'gemini';

List<LiveModel> knownLiveModels(ProviderConfig provider) => [
  if (_hasCalls(provider))
    for (final MapEntry(key: id, value: traits) in _gemini.entries)
      LiveModel(
        ref: ModelRef(provider.id, id),
        name: traits.name,
        voices: _voices,
      ),
];

/// Null when [ref] cannot be talked with. A model nobody listed is taken for one
/// like its newest relatives, if its name says that it is live.
LiveTraits? liveTraits(ProviderConfig provider, ModelRef ref) {
  if (!_hasCalls(provider)) return null;
  final id = geminiModelId(ref.model);
  return _gemini[id] ??
      (_isLive.hasMatch(id) && !_isOther.hasMatch(id)
          ? LiveTraits(name: id)
          : null);
}

final RegExp _isLive = RegExp(r'-live(?:-|$)|native-audio');

/// Translators and scribes, a model with a protocol of its own, and one that
/// never waits for a tool.
final RegExp _isOther = RegExp('translat|transcri|duplex|extended-thinking');
