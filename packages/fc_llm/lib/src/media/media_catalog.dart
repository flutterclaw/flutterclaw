import '../catalog/listed_media.dart';
import '../model/media_work.dart';
import '../model/model_info.dart';
import '../model/request.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';

/// How a provider is asked to do media work.
enum MediaRoute {
  /// `/audio/transcriptions`, with the recording as an uploaded file.
  upload,

  /// An ordinary answer of a model that hears.
  chat,

  /// `/images/generations` and `/images/edits` of OpenAI.
  openAiImages,
  xaiImages,

  /// `/images` of OpenRouter.
  openRouterImages,

  /// `generateContent` of Gemini.
  geminiImages,
}

/// The catalogs of models leave out those that do not chat, so the few that are
/// used here are listed with what their providers document.
List<MediaModel> knownMediaModels(ProviderConfig provider, MediaTask task) => [
  // OpenAI's limits of plan usage name image generation and the transcription API
  // among what a ChatGPT plan does not cover in other apps:
  // https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
  if (provider.id != 'chatgpt')
    for (final model
        in _models[(profileOf(provider).id, task)] ?? const <_Known>[])
      MediaModel(
        ref: ModelRef(provider.id, model.id),
        task: task,
        inputs: task == MediaTask.transcribe
            ? model.types ?? _commonSound
            : _pictures,
        price: model.price,
        perSecond: model.perSecond,
        perImage: model.perImage,
      ),
];

/// How [provider] does [task] with [info]; null when it cannot.
MediaRoute? routeOf(ProviderConfig provider, MediaTask task, ModelInfo info) {
  final id = profileOf(provider).id;
  final hears = info.inputs.contains('audio') && !info.isEstimate;
  return switch (task) {
    MediaTask.transcribe => switch (id) {
      'gemini' => MediaRoute.chat,
      'openrouter' => hears ? MediaRoute.chat : MediaRoute.upload,
      'openai' || 'groq' || 'mistral' || 'custom' => MediaRoute.upload,
      _ => null,
    },
    MediaTask.makeImages => switch (id) {
      'openai' || 'custom' => MediaRoute.openAiImages,
      'openrouter' => MediaRoute.openRouterImages,
      'gemini' => MediaRoute.geminiImages,
      'xai' => MediaRoute.xaiImages,
      // Many servers have this interface too. Only a model the user has named
      // is tried there.
      _
          when provider.wire == WireFormat.openAiChat ||
              provider.wire == WireFormat.openAiResponses =>
        MediaRoute.openAiImages,
      _ => null,
    },
  };
}

/// What [model] takes, when we do not list it ourselves.
Set<String> assumedInputs(MediaTask task, MediaRoute route, String model) =>
    switch (task) {
      MediaTask.transcribe =>
        route == MediaRoute.chat ? _geminiSound : _commonSound,
      // It makes pictures from words only, or takes them in another way.
      MediaTask.makeImages when tailOf(model).startsWith('dall-e-') => const {},
      MediaTask.makeImages => _pictures,
    };

typedef _Known = ({
  String id,
  Set<String>? types,
  ModelPrice? price,
  double? perSecond,
  double? perImage,
});

_Known _model(
  String id, {
  Set<String>? types,
  ModelPrice? price,
  double? perSecond,
  double? perImage,
}) => (
  id: id,
  types: types,
  price: price,
  perSecond: perSecond,
  perImage: perImage,
);

final Map<(String, MediaTask), List<_Known>> _models = {
  ('openai', MediaTask.transcribe): [
    _model('gpt-transcribe', perSecond: 0.0045 / 60),
  ],
  ('groq', MediaTask.transcribe): [
    _model('whisper-large-v3-turbo', perSecond: 0.04 / 3600),
    _model('whisper-large-v3', perSecond: 0.111 / 3600),
  ],
  ('mistral', MediaTask.transcribe): [
    _model('voxtral-mini-latest', perSecond: 0.0035 / 60),
  ],
  ('gemini', MediaTask.transcribe): [
    _model('gemini-3.5-flash-lite', types: _geminiSound),
  ],
  ('openrouter', MediaTask.transcribe): [
    _model('openai/gpt-transcribe'),
    _model('google/gemini-3.5-flash-lite', types: _geminiSound),
  ],
  ('openai', MediaTask.makeImages): [
    _model('gpt-image-2.6-flare', price: _gptImage),
    _model('gpt-image-2.6-sunburst', price: _gptImage),
  ],
  ('gemini', MediaTask.makeImages): [
    _model(
      'gemini-nano-banana-2.1',
      price: const ModelPrice(input: 1.5, output: 30),
    ),
    _model('gemini-nano-banana-3'),
  ],
  ('openrouter', MediaTask.makeImages): [
    _model('google/gemini-nano-banana-2.1'),
    _model('openai/gpt-image-2.6-flare'),
  ],
  ('xai', MediaTask.makeImages): [
    _model('grok-imagine-image-2.0', perImage: 0.04),
  ],
};

const ModelPrice _gptImage = ModelPrice(input: 8, output: 30);

const Set<String> _pictures = {'image/png', 'image/jpeg', 'image/webp'};

/// The formats of OpenAI and Groq.
const Set<String> _commonSound = {
  'audio/ogg',
  'audio/opus',
  'audio/mpeg',
  'audio/mp3',
  'audio/mp4',
  'audio/m4a',
  'audio/x-m4a',
  'audio/wav',
  'audio/webm',
  'audio/flac',
};

const Set<String> _geminiSound = {..._commonSound, 'audio/aac', 'audio/aiff'};
