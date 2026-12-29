import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../kernel/kernel.dart';
import '../../kernel/refuse.dart';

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
  /// about to save. Null also for plain http to a server on the internet: the
  /// configuration can be written without the check of [checkedAddress], and a
  /// key saved for that host must not travel in the clear.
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
    if (url == null || url.isScheme('http') && !isHomeAddress(url)) return null;
    final isLocal = (info?.isLocal ?? false) || isHomeAddress(url);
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

  /// The address for a region that was set without one.
  static Uri? _regional(ProviderInfo? info, JsonMap stored) {
    final region = stored.str('region') ?? '';
    return info?.wire == WireFormat.bedrock && isAwsRegion(region)
        ? bedrockEndpoint(region)
        : null;
  }

  /// Checks an address somebody typed and returns it without a slash at the
  /// end.
  static Uri checkedAddress(Uri url) {
    if (!url.isScheme('https') && !url.isScheme('http') ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      throw invalid(
        'base_url',
        'The address starts with https:// and has no password or query.',
      );
    }
    if (url.isScheme('http') && !isHomeAddress(url)) {
      throw invalid(
        'base_url',
        'Without https, your key and your messages could be read on the way. '
            'Plain http is only possible for servers in your own network.',
      );
    }
    return url.replace(path: url.path.replaceFirst(RegExp(r'/+$'), ''));
  }

  /// Whether [url] names a server in the user's own network, judging by the
  /// spelling.
  static bool isHomeAddress(Uri url) {
    final host = url.host.toLowerCase();
    if (host == 'localhost' || host == '::1') return true;
    if (host.contains(':')) return RegExp('^(?:f[cd]|fe[89ab])').hasMatch(host);
    final numbers = host.split('.').map(int.tryParse).toList();
    if (numbers case [final int a, final int b, final int _, final int _]) {
      return a == 10 ||
          a == 127 ||
          a == 192 && b == 168 ||
          a == 172 && b >= 16 && b < 32 ||
          a == 169 && b == 254 ||
          // Carrier range, which Tailscale uses for its devices.
          a == 100 && b >= 64 && b < 128;
    }
    // A bare number is an IPv4 address in disguise, not the name of a machine.
    if (RegExp(r'^(?:\d+|0x[0-9a-f]+)$').hasMatch(host)) return false;
    return !host.contains('.') ||
        const [
          '.local',
          '.lan',
          '.home.arpa',
          '.internal',
          '.ts.net',
        ].any(host.endsWith);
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
  supportsTools: info.supportsTools,
  supportsTemperature: info.supportsTemperature,
  inputs: info.inputs,
  price: info.price,
  isEstimate: true,
);
