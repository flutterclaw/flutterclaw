import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../this_phone.dart' show Trouble, TroubleKind;

/// Connects a company with a key. A key that cannot be one is rejected like one
/// that the company does not take.
Future<ProviderView> connectWithKey(
  ClawRuntime runtime,
  String providerId,
  String? key,
  KeyPlace place, {
  Uri? address,
}) async {
  try {
    return await runtime.models.connect(
      providerId,
      apiKey: key,
      baseUrl: address,
      place: place,
    );
  } on RuntimeRefusal catch (refusal) {
    if (refusal.field != 'api_key') rethrow;
    throw Trouble(TroubleKind.rejected, detail: refusal.detail);
  }
}

/// Connects a server of the user, such as Ollama at home, of which only the
/// address is known. With an [id], the server that has it gets another address,
/// name or key.
///
/// People type `http://192.168.1.20:11434`, while the protocol of OpenAI starts
/// at `/v1` there. So the usual places are tried until one of them has a list
/// of models.
Future<ProviderView> connectOwnServer(
  ClawRuntime runtime, {
  required String name,
  required Uri address,
  String? key,
  String? id,
}) async {
  final models = runtime.models;
  final bare = address.replace(path: address.path.replaceFirst(_slashes, ''));
  final places = _placesFor(bare);
  final known = id == null
      ? models.providers
            .where((view) => view.isCustom && _isAmong(places, view.baseUrl))
            .firstOrNull
      : _viewOf(models, id);
  if (id != null && known == null) {
    throw const Trouble(
      TroubleKind.notFound,
      detail: 'There is no such server.',
    );
  }
  final server = known?.id ?? _newId(runtime, name, bare.host);
  final before = _stored(runtime, server);
  final keysBefore = {
    for (final key in known?.keys ?? const <ProviderKey>[]) key.id,
  };
  Future<ProviderView> connect(_Place place, KeyPlace keyPlace) =>
      models.connect(
        server,
        apiKey: key,
        baseUrl: place.url,
        name: name.trim().isEmpty ? bare.host : name,
        place: keyPlace,
      );
  // The old key goes only once the new one has turned out to work here.
  Future<ProviderView> settle(_Place place) async {
    if (key != null) await connect(place, KeyPlace.only);
    return _viewOf(models, server)!;
  }

  try {
    for (final place in [
      // Where it answered until now comes first, unless it has moved away.
      if (known != null && _isAmong(places, known.baseUrl))
        ?_placeOf(known, before),
      ...places,
    ]) {
      await runtime.config.patch({
        'providers': {
          server: {'wire': place.wire},
        },
      });
      await connect(place, KeyPlace.first);
      // Somebody who gives a whole path knows what is there. Such a server need
      // not have a list.
      if (await _hasModels(models, server) || bare.path.isNotEmpty) {
        return await settle(place);
      }
    }
    throw const Trouble(
      TroubleKind.notFound,
      detail: 'No server with models answers at this address.',
    );
  } on Object {
    // Otherwise half a server stays in the list, or one that worked before does
    // not any more.
    if (known == null) {
      await _forget(runtime, server);
    } else {
      for (final key
          in _viewOf(models, server)?.keys ?? const <ProviderKey>[]) {
        if (!keysBefore.contains(key.id)) {
          await models.removeKey(server, key.id);
        }
      }
      await runtime.config.patch({
        'providers': {
          server: {
            for (final key in const ['wire', 'base_url', 'name', 'enabled'])
              key: before[key],
          },
        },
      });
    }
    rethrow;
  }
}

bool _isAmong(List<_Place> places, Uri address) =>
    places.any((place) => place.url == address);

final RegExp _slashes = RegExp(r'/+$');

typedef _Place = ({Uri url, String wire});

List<_Place> _placesFor(Uri address) {
  const openAi = 'openai_chat';
  const anthropic = 'anthropic_messages';
  if ('$address'.contains('anthropic')) {
    return [(url: address, wire: anthropic)];
  }
  return [
    if (address.path.isEmpty) (url: address.replace(path: '/v1'), wire: openAi),
    (url: address, wire: openAi),
    if (address.path.isEmpty) (url: address, wire: anthropic),
  ];
}

JsonMap _stored(ClawRuntime runtime, String id) =>
    asJsonMap(asJsonMap(runtime.config.value('providers'))?[id]) ?? const {};

/// How a server that is in the list already is reached.
_Place? _placeOf(ProviderView? known, JsonMap stored) =>
    switch ((known, stored['wire'])) {
      (final known?, final String wire) => (url: known.baseUrl, wire: wire),
      _ => null,
    };

/// Whether the server listed models, also if they only make pictures or write
/// down recordings. A page that is not there means no; a server
/// that cannot be reached or refuses the key is an error.
Future<bool> _hasModels(ModelService models, String id) async {
  try {
    return (await models.modelsOf(id, refresh: true)).isNotEmpty ||
        models.hasMediaModels(id);
  } on LlmException catch (error) {
    const isElsewhere = {
      LlmFailure.modelNotFound,
      LlmFailure.formatError,
      LlmFailure.incompleteResponse,
      LlmFailure.unknown,
    };
    if (error.status case 404 || 405) return false;
    if (isElsewhere.contains(error.failure)) return false;
    rethrow;
  }
}

ProviderView? _viewOf(ModelService models, String id) =>
    models.providers.where((view) => view.id == id).firstOrNull;

Future<void> _forget(ClawRuntime runtime, String id) async {
  try {
    await runtime.models.disconnect(id);
  } on RuntimeRefusal catch (refusal) {
    // It never came as far as being stored.
    if (refusal.reason != RefusalReason.notFound) rethrow;
  }
}

/// An id made of the name, which nobody has yet.
String _newId(ClawRuntime runtime, String name, String host) {
  final taken = {
    for (final view in runtime.models.providers) view.id,
    // Also those that are turned off or broken.
    if (runtime.config.value('providers') case final Map<Object?, Object?> all)
      for (final key in all.keys) '$key',
  };
  String slug(String text) => text
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  var stem = slug(name);
  if (stem.isEmpty) stem = slug(host);
  if (stem.isEmpty) stem = 'server';
  if (stem.length > 48) stem = stem.substring(0, 48);
  if (!taken.contains(stem)) return stem;
  for (var n = 2; ; n++) {
    if (!taken.contains('$stem-$n')) return '$stem-$n';
  }
}
