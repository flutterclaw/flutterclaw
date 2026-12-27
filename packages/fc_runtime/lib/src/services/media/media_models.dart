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
        provider.keys.any((key) => !key.isSignedIn));

MediaModel? _modelOf(
  Kernel kernel,
  String provider,
  MediaTask task, {
  required String? name,
}) => name == null
    ? kernel.llm.mediaModels(provider, task).firstOrNull
    : kernel.llm.mediaModel(ModelRef(provider, name), task);
