import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../kernel/kernel.dart';
import 'deaf_servers.dart';

/// Leaves the work to the phone itself, a word of Hermes.
const String onThisPhone = 'local';

/// Models that can do [task] with an account of the user, in the order in which
/// they are to be tried: the one from the settings, or one of every connected
/// provider that has any. Servers the user added come last, that of [own], the
/// model of the agent, before the others. Without a choice of the user, one that
/// was asked in vain lately is missing among those for recordings, unless
/// [withLeftOut] is set.
List<MediaModel> mediaModelsFor(
  Kernel kernel,
  MediaTask task, {
  ModelRef? own,
  bool withLeftOut = false,
}) {
  final section = switch (task) {
    MediaTask.transcribe => 'stt',
    MediaTask.makeImages => 'image_gen',
  };
  String? modelOf(String provider) => switch (task) {
    MediaTask.transcribe => _earsOf(kernel, provider),
    MediaTask.makeImages => _nameAt(kernel, '$section.model'),
  };

  if (!kernel.setting('$section.enabled', true)) return const [];
  final chosen = kernel.setting('$section.provider', 'auto').trim();
  switch (chosen) {
    case 'off' || onThisPhone:
      return const [];
    case '' || 'auto':
      return [
        if (task == MediaTask.makeImages) ..._named(kernel, modelOf('')),
        for (final provider in _inOrder(kernel, own))
          if (_hasKey(provider))
            if (_modelOf(
                  kernel,
                  provider.id,
                  task,
                  // Its owner is one provider, which nobody chose here.
                  name: task == MediaTask.transcribe
                      ? modelOf(provider.id)
                      : null,
                )
                case final model?
                when withLeftOut ||
                    task != MediaTask.transcribe ||
                    !_isLeftOut(kernel, provider, model))
              model,
      ];
    default:
      return [
        ?_modelOf(
          kernel,
          chosen,
          task,
          name:
              modelOf(chosen) ??
              (task == MediaTask.transcribe &&
                      _isCustom(kernel, chosen) &&
                      kernel.llm.mediaModels(chosen, task).isEmpty
                  ? _usualEars
                  : null),
        ),
      ];
  }
}

/// What most servers for speech call their model.
const String _usualEars = 'whisper-1';

/// Models that may be able to write down recordings on servers the user added.
/// Nobody knows, so they are tried after those of [mediaModelsFor], that on the
/// server of [own], the model of the agent, first. One that has answered that it
/// cannot, or that was not there a moment ago, is left out.
List<MediaModel> guessedEars(Kernel kernel, {ModelRef? own}) {
  final choice = kernel.setting('stt.provider', 'auto').trim();
  if (!kernel.setting('stt.enabled', true) ||
      choice.isNotEmpty && choice != 'auto') {
    return const [];
  }
  return [
    for (final server in _unprovenEars(kernel, own))
      if (kernel.llm.mediaModel(
            ModelRef(server.id, _usualEars),
            MediaTask.transcribe,
          )
          case final model? when !_isLeftOut(kernel, server, model))
        model,
  ];
}

bool _isLeftOut(Kernel kernel, ProviderView server, MediaModel model) =>
    server.isCustom &&
    kernel.deafServers.isLeftOut(
      model.ref,
      server.baseUrl,
      now: kernel.now,
      isMetered: kernel.host.status.isMetered,
    );

/// Keeps in mind that the server of [model] cannot write down recordings, or
/// cannot be reached, if [error] says so and it is one the user added. Unless
/// [isGuess], it is known to have the model: then a refusal, as of a key without
/// credit, may be over soon.
void noteDeafServer(
  Kernel kernel,
  ModelRef model,
  LlmException error, {
  required bool isGuess,
}) {
  final status = kernel.host.status;
  // Without a network nothing is learned about the server.
  final isAway = DeafServers.isAway(error) && status.isOnline;
  if (!isAway && !DeafServers.isMeantBy(error)) return;
  final server = kernel.models.providers
      .where((it) => it.id == model.provider && it.isCustom)
      .firstOrNull;
  if (server == null) return;
  if (isAway || !isGuess && !DeafServers.isWithoutEars(error)) {
    kernel.deafServers.addAway(
      model,
      server.baseUrl,
      now: kernel.now,
      isMetered: status.isMetered,
    );
  } else {
    kernel.deafServers.add(model, server.baseUrl);
  }
}

/// Ids of the servers the user added that may be able to do [task], in the order
/// in which they are tried with the default model.
List<String> serversToTry(Kernel kernel, MediaTask task) =>
    task == MediaTask.transcribe
    ? [
        for (final server in _unprovenEars(kernel, kernel.models.defaultModel))
          server.id,
      ]
    : const [];

List<ProviderView> _unprovenEars(Kernel kernel, ModelRef? own) {
  final able = providersAbleTo(kernel, MediaTask.transcribe).toSet();
  return [
    for (final provider in _inOrder(kernel, own))
      if (provider.isCustom && _hasKey(provider) && !able.contains(provider.id))
        provider,
  ];
}

/// Companies first, then the servers the user added, that of [own] before the
/// others.
List<ProviderView> _inOrder(Kernel kernel, ModelRef? own) {
  final all = kernel.models.providers;
  return [
    ...all.where((it) => !it.isCustom),
    ...all.where((it) => it.isCustom && it.id == own?.provider),
    ...all.where((it) => it.isCustom && it.id != own?.provider),
  ];
}

/// The model called [name] in the settings, when nobody has said whose it is: of
/// the provider that is known for it, or else of the servers the user added.
List<MediaModel> _named(Kernel kernel, String? name) {
  if (name == null) return const [];
  final models = [
    for (final provider in kernel.models.providers)
      if (_hasKey(provider))
        ?kernel.llm.mediaModel(
          ModelRef(provider.id, name),
          MediaTask.makeImages,
        ),
  ];
  final known = [
    for (final model in models)
      if (kernel.llm
          .mediaModels(model.ref.provider, MediaTask.makeImages)
          .any((it) => it.ref == model.ref))
        model,
  ];
  if (known.isNotEmpty) return known;
  return [
    for (final model in models)
      if (_isCustom(kernel, model.ref.provider)) model,
  ];
}

/// Every model that can make pictures with the accounts of the user, for an
/// agent to choose from. Where the user has chosen a provider, only its models.
List<MediaModel> pictureModels(Kernel kernel, {ModelRef? own}) {
  const task = MediaTask.makeImages;
  final first = mediaModelsFor(kernel, task, own: own);
  final refs = <ModelRef>{};
  return [
    for (final model in [
      ...first,
      for (final provider in {for (final model in first) model.ref.provider})
        ...kernel.llm.mediaModels(provider, task),
    ])
      if (refs.add(model.ref)) model,
  ];
}

/// Ids of the connected providers that can do [task], in the order in which they
/// are tried when nobody has chosen one.
List<String> providersAbleTo(Kernel kernel, MediaTask task) => [
  for (final provider in _inOrder(kernel, kernel.models.defaultModel))
    if (_hasKey(provider) &&
        (kernel.llm.mediaModels(provider.id, task).isNotEmpty ||
            // The user has said with which model.
            provider.isCustom &&
                switch (task) {
                  MediaTask.transcribe => _earsOf(kernel, provider.id) != null,
                  MediaTask.makeImages => _isPainter(kernel, provider.id),
                }))
      provider.id,
];

/// The models for [task] of the connected provider [id]: those that it is known
/// for or lists, and the one that the settings name.
List<MediaModel> mediaModelsOf(Kernel kernel, String id, MediaTask task) {
  final provider = kernel.models.providers
      .where((it) => it.id == id && _hasKey(it))
      .firstOrNull;
  if (provider == null) return const [];
  final known = kernel.llm.mediaModels(id, task);
  final name = switch (task) {
    MediaTask.transcribe => _earsOf(kernel, id),
    MediaTask.makeImages when _nameAt(kernel, 'image_gen.provider') == id =>
      _nameAt(kernel, 'image_gen.model'),
    MediaTask.makeImages => null,
  };
  return [
    ...known,
    if (name != null && known.every((model) => model.ref.model != name))
      ?kernel.llm.mediaModel(ModelRef(id, name), task),
  ];
}

/// The provider that the settings name for pictures although it is not connected,
/// so that no other one makes them.
String? missingPainter(Kernel kernel) {
  final chosen = _nameAt(kernel, 'image_gen.provider');
  if (chosen == null || const {'auto', 'off', onThisPhone}.contains(chosen)) {
    return null;
  }
  final views = kernel.models.providers.where((it) => it.id == chosen);
  return views.any(_hasKey) ? null : views.firstOrNull?.name ?? chosen;
}

/// Whether the settings name [provider] and its model for pictures.
bool _isPainter(Kernel kernel, String provider) {
  final name = _nameAt(kernel, 'image_gen.model');
  return name != null &&
      _nameAt(kernel, 'image_gen.provider') == provider &&
      kernel.llm.mediaModel(ModelRef(provider, name), MediaTask.makeImages) !=
          null;
}

/// The model for recordings that the settings name for [provider].
String? _earsOf(Kernel kernel, String provider) =>
    _nameAt(kernel, 'stt.$provider.model');

String? _nameAt(Kernel kernel, String path) {
  final name = kernel.setting(path, '').trim();
  return name.isEmpty ? null : name;
}

bool _isCustom(Kernel kernel, String provider) =>
    kernel.models.providers.any((it) => it.id == provider && it.isCustom);

/// A subscription to one of these pays for conversations only.
bool _hasKey(ProviderView provider) =>
    provider.isConfigured &&
    (!const {'openai', 'xai'}.contains(provider.id) ||
        provider.keys.isEmpty ||
        provider.keys.any((key) => !key.isSignedIn && !key.isPaused));

MediaModel? _modelOf(
  Kernel kernel,
  String provider,
  MediaTask task, {
  required String? name,
}) => name == null
    ? kernel.llm.mediaModels(provider, task).firstOrNull
    : kernel.llm.mediaModel(ModelRef(provider, name), task);
