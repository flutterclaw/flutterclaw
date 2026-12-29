import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../kernel/kernel.dart';

/// Leaves the work to the phone itself, a word of Hermes.
const String onThisPhone = 'local';

/// Models that can do [task] with an account of the user, in the order in which
/// they are to be tried: the one from the settings, or one of every connected
/// provider that has any.
List<MediaModel> mediaModelsFor(Kernel kernel, MediaTask task) {
  final section = switch (task) {
    MediaTask.transcribe => 'stt',
    MediaTask.makeImages => 'image_gen',
  };
  String? modelOf(String provider) {
    final name = switch (task) {
      MediaTask.transcribe => kernel.setting('$section.$provider.model', ''),
      MediaTask.makeImages => kernel.setting('$section.model', ''),
    }.trim();
    return name.isEmpty ? null : name;
  }

  if (!kernel.setting('$section.enabled', true)) return const [];
  final chosen = kernel.setting('$section.provider', 'auto').trim();
  switch (chosen) {
    case 'off' || onThisPhone:
      return const [];
    case '' || 'auto':
      return [
        if (task == MediaTask.makeImages) ..._named(kernel, modelOf('')),
        for (final provider in kernel.models.providers)
          if (_hasKey(provider))
            ?_modelOf(
              kernel,
              provider.id,
              task,
              // Its owner is one provider, which nobody chose here.
              name: task == MediaTask.transcribe ? modelOf(provider.id) : null,
            ),
      ];
    default:
      return [
        ?_modelOf(
          kernel,
          chosen,
          task,
          // What most servers for speech call their model.
          name:
              modelOf(chosen) ??
              (task == MediaTask.transcribe && _isCustom(kernel, chosen)
                  ? 'whisper-1'
                  : null),
        ),
      ];
  }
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
List<MediaModel> pictureModels(Kernel kernel) {
  const task = MediaTask.makeImages;
  final first = mediaModelsFor(kernel, task);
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
  for (final provider in kernel.models.providers)
    if (_hasKey(provider) &&
        kernel.llm.mediaModels(provider.id, task).isNotEmpty)
      provider.id,
];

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
