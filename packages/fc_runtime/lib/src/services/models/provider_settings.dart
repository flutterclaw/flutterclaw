import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';
import '../../tools/net/host_kind.dart';

const Map<String, WireFormat> wireNames = {
  'openai_chat': WireFormat.openAiChat,
  'openai_responses': WireFormat.openAiResponses,
  'anthropic_messages': WireFormat.anthropicMessages,
  'gemini': WireFormat.gemini,
  'bedrock': WireFormat.bedrock,
};

/// `providers.<id>` in the configuration, combined with what the app knows
/// about the provider.
final class ProviderSettings {
  const ProviderSettings(this._kernel);

  final Kernel _kernel;

  JsonMap get _all => asJsonMap(_kernel.config.value('providers')) ?? const {};

  /// Ids of the providers the user added and did not turn off.
  List<String> get addedIds => [
    for (final entry in _all.entries)
      if (asJsonMap(entry.value)?.boolean('enabled') ?? true) entry.key,
  ];

  /// Ids of all providers that the configuration mentions, usable or not.
  Iterable<String> get storedIds => _all.keys;

  /// Whether the configuration mentions [id], usable or not.
  bool isStored(String id) => _all.containsKey(id);

  ProviderInfo? known(String id) => _kernel.llm.knownProviders
      .where((provider) => provider.id == id)
      .firstOrNull;

  /// Null when the user never added it, turned it off, or when the address is
  /// missing.
  ProviderConfig? find(String id) =>
      addedIds.contains(id) ? configFor(id) : null;

  /// What requests to [id] use. [baseUrl] and [name] are values the user is
  /// about to save. Null also for the usual server of a company without its
  /// encryption: it answers nobody there, and the key saved for that host must
  /// not travel in the clear because somebody has changed the configuration.
  ProviderConfig? configFor(String id, {Uri? baseUrl, String? name}) {
    final stored = _all.object(id) ?? const {};
    final info = known(id);
    final url =
        baseUrl ??
        switch (stored.text('base_url')) {
          final text? => Uri.tryParse(text),
          null => null,
        } ??
        _regional(info, stored) ??
        info?.baseUrl;
    if (url == null || info != null && _lacksEncryption(url, info)) return null;
    final isLocal = (info?.isLocal ?? false) || isAtHome(url);
    return ProviderConfig(
      id: id,
      name: name ?? stored.text('name') ?? info?.name ?? url.host,
      baseUrl: url,
      wire:
          wireNames[stored.str('wire')] ?? info?.wire ?? WireFormat.openAiChat,
      // What the address says wins: a request is signed for where it goes.
      region: bedrockRegionOf(url) ?? stored.text('region'),
      contextWindow: stored.integer('context_window'),
      isCustom: info == null,
      isLocal: isLocal,
    );
  }

  static bool _lacksEncryption(Uri url, ProviderInfo info) =>
      url.isScheme('http') &&
      info.baseUrl.isScheme('https') &&
      url.host == info.baseUrl.host;

  /// The address for a region that was set without one.
  static Uri? _regional(ProviderInfo? info, JsonMap stored) {
    final region = stored.str('region') ?? '';
    return info?.wire == WireFormat.bedrock && isAwsRegion(region)
        ? bedrockEndpoint(region)
        : null;
  }

  /// Checks an address somebody typed and returns it without a slash at the
  /// end. A server on the internet may do without encryption: whoever has set it
  /// up decides that, and the app says what it means.
  static Uri checkedAddress(Uri url) {
    if (!url.isScheme('https') && !url.isScheme('http') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      throw invalid(
        'base_url',
        'The address starts with https:// or http:// and has no password or '
            'query.',
      );
    }
    return url.replace(path: url.path.replaceFirst(RegExp(r'/+$'), ''));
  }
}

/// [info], whose numbers are guesses, with the window the user configured.
ModelInfo withContextWindow(ModelInfo info, int window) => ModelInfo(
  ref: info.ref,
  contextWindow: window,
  name: info.name,
  maxOutput: switch (info.maxOutput) {
    // An answer as long as the window would leave no room to ask.
    final max? when max > window ~/ 2 => window ~/ 2,
    final max => max,
  },
  efforts: info.efforts,
  defaultEffort: info.defaultEffort,
  supportsTools: info.supportsTools,
  supportsTemperature: info.supportsTemperature,
  inputs: info.inputs,
  price: info.price,
  isEstimate: true,
  isSaidToTrain: info.isSaidToTrain,
);
