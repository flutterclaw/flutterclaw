import 'package:fc_core/fc_core.dart' show JsonRead;
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';

import '../api/web_search.dart';
import '../this_phone.dart' show Live, Trouble, TroubleKind;
import 'node_link.dart';

final Logger _log = Logger('app.search');

/// The search service of the agents. The choice is in the configuration, the
/// keys are in the keychain.
final class NodeWebSearch implements WebSearch {
  NodeWebSearch(this._link);

  final NodeLink _link;

  /// Names under which the tool of the runtime looks for the keys.
  static const Map<SearchService, String> secretNames = {
    SearchService.brave: WebSecrets.brave,
    SearchService.tavily: WebSecrets.tavily,
  };

  late final Mirror<WebSearchState> _state = Mirror(
    const WebSearchState(),
    _states,
    isWorthTelling: (before, after) => before != after,
  );

  List<Mirror<Object?>> get mirrors => [_state];

  static Stream<WebSearchState> _states(LocalNode node) =>
      mirrored(() => null, [
        catalogChanges(node, const {Catalog.config}),
      ]).asyncMap((_) => _read(node));

  static Future<WebSearchState> _read(LocalNode node) async {
    final ClawRuntime(:config, :host) = node.runtime;
    final withKey = <SearchService>{};
    for (final MapEntry(key: service, value: name) in secretNames.entries) {
      try {
        final key = await host.secrets.read(name);
        if (key != null && key.trim().isNotEmpty) withKey.add(service);
      } on Object catch (error) {
        // Such as before the first unlock. The tool cannot read it then either.
        _log.warning('A key was not read: ${error.runtimeType}');
      }
    }
    final server = Uri.tryParse(_text(config, 'web.searxng_url'));
    return WebSearchState(
      chosen: _serviceOf(_text(config, 'web.search_backend')),
      withKey: withKey,
      server: server == null || server.host.isEmpty ? null : server,
    );
  }

  static String _text(ConfigService config, String path) =>
      '${config.value(path) ?? ''}'.trim();

  /// Hermes has other names for two of them.
  static SearchService? _serviceOf(String id) => switch (id.toLowerCase()) {
    '' => SearchService.automatic,
    'ddgs' => SearchService.duckDuckGo,
    'brave-free' => SearchService.brave,
    final id =>
      SearchService.values.where((service) => service.id == id).firstOrNull,
  };

  @override
  Live<WebSearchState> get state => _state.live;

  @override
  Future<void> choose(SearchService service) => _patch({
    'search_backend': service == SearchService.automatic ? null : service.id,
  });

  @override
  Future<void> setServer(Uri? address) =>
      _patch({'searxng_url': address == null ? null : '$address'});

  Future<void> _patch(Map<String, Object?> web) =>
      _link.change(_patching({'web': web}));

  static Future<void> Function(LocalNode node) _patching(
    Map<String, Object?> patch,
  ) =>
      (node) => node.runtime.config.patch(patch);

  @override
  Future<void> setKey(SearchService service, String key) =>
      _change(_storing(_nameOf(service), key.trim()));

  @override
  Future<void> removeKey(SearchService service) =>
      _change(_storing(_nameOf(service), null));

  static String _nameOf(SearchService service) =>
      secretNames[service] ??
      (throw ArgumentError.value(service, 'service', 'It has no key'));

  static Future<void> Function(LocalNode node) _storing(
    String name,
    String? key,
  ) => (node) async {
    final secrets = node.runtime.host.secrets;
    key == null || key.isEmpty
        ? await secrets.delete(name)
        : await secrets.write(name, key);
  };

  /// Nothing announces a change in the keychain, so the state is read again.
  Future<void> _change(Future<void> Function(LocalNode node) task) async {
    await _link.change(task);
    _state.live.value = await _link.read(_read);
  }

  @override
  Future<int> tryOut(String word) => _link.read(_searching(word));

  static Future<int> Function(LocalNode node) _searching(String word) =>
      (node) => _search(node, word);

  static Future<int> _search(LocalNode node, String word) async {
    final ClawRuntime(:agents, :tools) = node.runtime;
    // The service is tried, not the tools of one agent. The default one comes
    // first.
    final agent = agents.all.firstWhere(
      (agent) => !agent.disabledToolsets.contains('web'),
      orElse: () => agents.defaultAgent,
    );
    final result = await tools.invoke(
      'web_search',
      {'query': word, 'limit': 5},
      agentId: agent.id,
      by: Principal.owner,
    );
    return resultsIn(result);
  }

  /// How many results there are. That another service stepped in is a failure
  /// here: the user wants to know whether the one they set up works.
  @visibleForTesting
  static int resultsIn(ToolResult result) {
    final problem = result.data.str('problem');
    if (result.isError || problem != null) {
      throw Trouble(
        TroubleKind.refusedByMachine,
        detail: result.text,
        reason: problem,
      );
    }
    return switch (result.data['results']) {
      final List<Object?> results => results.length,
      _ => 0,
    };
  }
}
