import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart' show MediaModel, readableName;
import 'package:fc_runtime/fc_runtime.dart';

import '../api/media_work.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';

/// The choices are in the configuration, voice notes under `stt` and pictures
/// under `image_gen`.
final class NodeMediaWork implements MediaWork {
  NodeMediaWork(this._link);

  final NodeLink _link;

  late final Map<MediaTask, Mirror<MediaSetup>> _setups = {
    for (final task in MediaTask.values)
      task: Mirror(
        const MediaSetup(),
        _setupsOf(task),
        isWorthTelling: (before, after) => before != after,
      ),
  };

  Iterable<Mirror<Object?>> get mirrors => _setups.values;

  static Stream<MediaSetup> Function(LocalNode node) _setupsOf(
    MediaTask task,
  ) =>
      (node) => mirrored(() => _read(node, task), [
        catalogChanges(node, const {Catalog.models, Catalog.config}),
      ]);

  static MediaSetup _read(LocalNode node, MediaTask task) {
    final ClawRuntime(:config, :models, :host) = node.runtime;
    final isSound = task == MediaTask.transcribe;
    final chosen = '${config.value(_provider(task)) ?? ''}'.trim();
    return MediaSetup(
      chosen: isSound && config.value('stt.enabled') == false
          ? MediaChoice.never
          : chosen.isEmpty
          ? MediaChoice.automatic
          : MediaChoice(chosen),
      offers: [
        for (final provider in models.providers)
          if (provider.isConfigured)
            for (final model in models.mediaModelsOf(provider.id, task))
              _offer(model),
      ],
      inUse: switch (models.mediaModelsFor(task).firstOrNull) {
        final model? => _offer(model),
        null => null,
      },
      providers: models.providersFor(task),
      servers: models.serversFor(task),
      hasPhone: isSound && _canListen(host.status),
    );
  }

  static MediaOffer _offer(MediaModel model) => MediaOffer(
    provider: model.ref.provider,
    id: model.ref.model,
    name: model.name ?? readableName(model.ref.model),
    perImage: model.perImage,
  );

  static String _provider(MediaTask task) => switch (task) {
    MediaTask.transcribe => 'stt.provider',
    MediaTask.makeImages => 'image_gen.provider',
  };

  /// Android recognizes speech in a file since version 13.
  static bool _canListen(DeviceStatus phone) => switch (phone.platform) {
    'ios' => true,
    'android' => (int.tryParse(phone.osVersion.split('.').first) ?? 0) >= 13,
    _ => false,
  };

  @override
  Live<MediaSetup> of(MediaTask task) => _setups[task]!.live;

  @override
  Future<void> choose(MediaTask task, MediaChoice choice, {String? model}) =>
      _link.change(_choosing(task, choice.id, model));

  static Future<void> Function(LocalNode node) _choosing(
    MediaTask task,
    String id,
    String? model,
  ) => (node) async {
    final config = node.runtime.config;
    final provider = id == MediaChoice.automatic.id ? null : id;
    final isOther = config.value(_provider(task)) != provider;
    await config.patch(switch (task) {
      MediaTask.transcribe when id == MediaChoice.never.id => const {
        'stt': {'enabled': false},
      },
      MediaTask.transcribe => {
        'stt': {
          'enabled': null,
          'provider': provider,
          if (model != null) id: {'model': model},
        },
      },
      // The model belongs to the provider that was chosen before.
      MediaTask.makeImages => {
        'image_gen': {
          'provider': provider,
          if (model != null || isOther) 'model': model,
        },
      },
    });
  };
}
