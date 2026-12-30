import 'package:fc_client/fc_client.dart';
import 'package:fc_llm/fc_llm.dart';
// The catalog of the app itself: names and prices as people get to see them.
import 'package:fc_llm/src/catalog/model_registry.dart';

/// The models of [accounts] as the phone tells them, from id to name of the
/// account. OpenRouter has hundreds of them.
ModelMenu catalogMenu(
  Map<String, String> accounts, {
  String? defaultId,
  Map<String, String> warnings = const {},
  bool Function(ModelInfo info)? where,
}) {
  final catalog = ModelRegistry(const _NoProviders());
  return ModelMenu(
    options: [
      for (final MapEntry(key: id, value: name) in accounts.entries)
        for (final info in catalog.modelsOf(id))
          if (where?.call(info) ?? true)
            ModelOption(
              id: '${info.ref}',
              name: info.name ?? info.ref.model,
              provider: id,
              providerName: name,
              efforts: [for (final effort in info.efforts) effort.name],
              seesImages: info.supportsImages,
              contextWindow: info.isEstimate ? null : info.contextWindow,
              price: switch (info.price) {
                final price? => (input: price.input, output: price.output),
                null => null,
              },
              warning: warnings[id],
            ),
    ],
    defaultId: defaultId,
    defaultProvider: defaultId?.split('/').first,
  );
}

final class _NoProviders implements ProviderDirectory {
  const _NoProviders();

  @override
  ProviderConfig? provider(String id) => null;
}
