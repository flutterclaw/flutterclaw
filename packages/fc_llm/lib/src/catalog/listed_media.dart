import 'package:fc_core/fc_core.dart';

import '../model/media_work.dart';
import 'model_table.dart';

/// Ids of models for media work, as the server that listed them calls them.
typedef ListedMedia = Map<MediaTask, List<String>>;

/// The models for pictures and for recordings in the list of a server.
ListedMedia readListedMedia(JsonMap json) {
  final found = {for (final task in MediaTask.values) task: <String>[]};
  for (final entry in modelEntries(json)) {
    final id = entry.text('id') ?? entry.text('name');
    if (id == null) continue;
    if (mediaTaskOf(id, entry) case final task?) found[task]!.add(id);
  }
  // The oldest one of OpenAI makes the poorest pictures.
  final pictures = found[MediaTask.makeImages]!;
  final old = pictures.where((id) => tailOf(id) == 'dall-e-2').toList();
  pictures
    ..removeWhere(old.contains)
    ..addAll(old);
  return found;
}

/// What the model [id] is for, by what its server says in [entry], or else by
/// its name. Null for one that chats, also when it sees or hears.
MediaTask? mediaTaskOf(String id, JsonMap entry) {
  // What a model takes and gives leaves no doubt.
  final architecture = entry.object('architecture');
  final gives = _words([
    ...?architecture?.strings('output_modalities'),
    ...entry.strings('output_modalities'),
  ]);
  final takes = _words([
    ...?architecture?.strings('input_modalities'),
    ...entry.strings('input_modalities'),
  ]);
  if (gives.isNotEmpty) {
    if (gives.length == 1 && gives.contains('image')) {
      return MediaTask.makeImages;
    }
    return gives.contains('text') &&
            takes.length == 1 &&
            takes.contains('audio')
        ? MediaTask.transcribe
        : null;
  }

  final kinds = _words([
    for (final key in const ['type', 'model_type', 'mode', 'task'])
      ?entry.text(key),
  ]);
  final uses = _words([
    ...entry.strings('supported_endpoint_types'),
    ...entry.strings('supported_endpoints'),
    ...entry.strings('endpoints'),
    ...entry.strings('tasks'),
  ]);
  if (kinds.contains('image') || {...kinds, ...uses}.any(_makes.contains)) {
    return MediaTask.makeImages;
  }
  if ({...kinds, ...uses}.any(_hears.contains)) return MediaTask.transcribe;
  if (kinds.any(_others.contains)) return null;
  return mediaTaskByName(id);
}

/// Strict on purpose: many models have a word for pictures in their name and
/// only look at them.
MediaTask? mediaTaskByName(String id) {
  final name = tailOf(id);
  if (_paints.hasMatch(name) && !_onlyHelpsPainting.hasMatch(name)) {
    return MediaTask.makeImages;
  }
  return _listens.hasMatch(name) && !_listensOtherwise.hasMatch(name)
      ? MediaTask.transcribe
      : null;
}

/// The name in [id] without the companies before it, in lower case.
String tailOf(String id) => id.substring(id.lastIndexOf('/') + 1).toLowerCase();

Set<String> _words(Iterable<String> values) => {
  for (final value in values)
    value
        .toLowerCase()
        .replaceAll(RegExp('[_ ]'), '-')
        .replaceFirst(RegExp(r'^/?(?:v1/)?'), ''),
};

const Set<String> _makes = {
  'image-generation',
  'image-generations',
  'images-generations',
  'images/generations',
  'text-to-image',
};
const Set<String> _hears = {
  'transcribe',
  'transcription',
  'audio-transcription',
  'audio-transcriptions',
  'audio/transcriptions',
  'speech-to-text',
  'automatic-speech-recognition',
  'stt',
  'asr',
};

/// Kinds that say for sure that a model is for something else.
const Set<String> _others = {
  'chat',
  'language',
  'llm',
  'vlm',
  'code',
  'completion',
  'text-generation',
  'image-text-to-text',
  'embedding',
  'embeddings',
  'rerank',
  'moderation',
  'video',
  'tts',
  'text-to-speech',
  'audio-speech',
};

final RegExp _paints = RegExp(
  r'^(?:dall-e(?:-|$)|(?:chat)?gpt-image(?:-|$)|flux(?:[-._:\d]|$)|'
  r'stable-?diffusion|sdxl|sd-?(?:3|turbo|xl)|imagen(?:-|$)|qwen-image|'
  r'z-image|hidream|hunyuan-?image|kolors|seedream|ideogram|recraft|'
  r'cogview|playground-v|kandinsky|pixart)',
);

/// These work on a picture that is there, or on the words for one.
final RegExp _onlyHelpsPainting = RegExp(
  'edit|inpaint|fill|canny|depth|redux|upscal|controlnet|lora|prompt|caption|'
  'encoder|embed|detect|classif',
);

final RegExp _listens = RegExp(
  r'(?:^|-)whisper(?:[-._:]|$)|(?:^|-)transcribe(?:-|$)|^voxtral|^parakeet|'
  r'^sense-?voice|^moonshine|^paraformer|(?:^|-)asr(?:[-._:]|$)',
);

/// Speaks, listens over an open connection, or answers in another shape.
final RegExp _listensOtherwise = RegExp('tts|realtime|live|diariz|embed|vad');
