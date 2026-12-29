import 'package:fc_core/fc_core.dart';

import '../../api/mcp_server.dart';
import '../../api/principal.dart';
import '../../api/refusal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../mcp/mcp_settings.dart';
import '../../services/shared/names.dart';
import '../net/shown_address.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';

/// `mcp_manage`: the services whose tools the agents use.
///
/// From then on a service gets what the agents send to its tools, so each one is
/// agreed to by itself, on a card with its address and its tools.
final class McpManageTool extends Tool
    implements OwnerOnly, LooksUpCalls, NeedsConsent, OpensAddresses {
  McpManageTool(this._kernel, {required this._mayLookAt});

  static const int _maxNames = 20;

  final Kernel _kernel;

  /// Whether a call tells nobody anything when its address is asked before the
  /// user has answered.
  final bool Function(Tool tool, JsonMap arguments, ToolContext context)
  _mayLookAt;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'mcp_manage',
    description:
        'The MCP servers whose tools you can use, for example of a notes or '
        'project service. list shows them with their tools; add connects one '
        'over HTTP; remove forgets one with its token. Each new one is shown '
        'to the user first. Its tools are there from the next step on, under '
        'mcp_<name>_<tool>. Only the user can add one that is started by a '
        'command, such as npx or uvx: in the app, under Services.',
    parameters: schema(
      {
        'action': oneOf(const ['list', 'add', 'remove'], 'What to do.'),
        'name': text(
          'add, remove: a short name in lowercase letters, digits and -.',
        ),
        'url': text('add: the address of its MCP endpoint, usually https.'),
        'token': text(
          'add: its bearer token, only when the user gave you one. Without it '
          'the user can enter it in the app, which is safer.',
        ),
      },
      required: ['action'],
    ),
    toolset: 'services',
    risk: ToolRisk.read,
    hasUntrustedOutput: true,
    timeout: const Duration(minutes: 1),
    surfaces: const {Surface.app, Surface.client, Surface.directMessage},
  );

  static String? _actionOf(JsonMap arguments) =>
      arguments.str('action')?.trim();

  static bool _isAdd(JsonMap arguments) => _actionOf(arguments) == 'add';

  @override
  ToolRisk riskOf(JsonMap arguments) =>
      _actionOf(arguments) == 'list' ? ToolRisk.read : ToolRisk.control;

  @override
  bool needsConsent(JsonMap arguments) => _isAdd(arguments);

  @override
  bool get looksUpScope => false;

  @override
  List<WebRequest> requestsOf(JsonMap arguments) => [
    if (_isAdd(arguments))
      if (_addressIn(arguments) case final url?) WebRequest(url),
  ];

  /// The address of a new server, or null when it cannot be one.
  static Uri? _addressIn(JsonMap arguments) {
    final url = Uri.tryParse(arguments.text('url')?.trim() ?? '');
    return url != null &&
            url.host.isNotEmpty &&
            url.userInfo.isEmpty &&
            (url.isScheme('https') || url.isScheme('http'))
        ? url.removeFragment()
        : null;
  }

  static String _nameIn(JsonMap arguments) => idFromName(
    arguments.text('name') ?? _addressIn(arguments)?.host ?? '',
    fallback: 'service',
  );

  static bool _hasToken(JsonMap arguments) =>
      arguments.text('token')?.trim().isNotEmpty ?? false;

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      switch (_actionOf(arguments)) {
        'add' => _card(arguments, say),
        'remove' => ToolActionSummary(
          action: say('Remove the service: {name}', {
            'name': oneLine(arguments.text('name') ?? '', 100),
          }),
          explanation: say(
            'The agents lose its tools, and its key is deleted from this '
            'phone.',
          ),
          facts: const ActionFacts(operation: 'remove'),
        ),
        _ => ToolActionSummary(
          action: say('List the services'),
          explanation: say('Shows the services the agents can use.'),
          facts: const ActionFacts(operation: 'list'),
        ),
      };

  static ToolActionSummary _card(
    JsonMap arguments,
    Phrases say, [
    List<String> about = const [],
  ]) {
    final url = _addressIn(arguments);
    return ToolActionSummary(
      action: [
        say('Add a service: {name}', {'name': _nameIn(arguments)}),
        say('Address: {address}', {
          'address': url == null
              ? redactSecrets(oneLine(arguments.text('url') ?? '', 500))
              : '${shownAddress(url)}',
        }),
        if (_hasToken(arguments)) say('It gets the key from this chat.'),
        if (url != null && url.isScheme('http') && !isNearbyServer(url))
          say(
            'The connection is not encrypted, so others could read what the '
            'agents send.',
          ),
        ...about,
      ].join('\n'),
      explanation: say(
        'All your agents can then use its tools. What they send to one goes to '
        'this address.',
      ),
      facts: ActionFacts(operation: 'add', site: url?.host, canBeUndone: true),
    );
  }

  @override
  Future<ToolActionSummary> lookUp(
    JsonMap arguments,
    ToolContext context,
  ) async {
    final say = context.say;
    final url = _addressIn(arguments);
    if (!_isAdd(arguments) || url == null) return describe(arguments, say);
    return _card(arguments, say, [await _offerOf(url, arguments, context)]);
  }

  /// What the server says it can do.
  Future<String> _offerOf(
    Uri url,
    JsonMap arguments,
    ToolContext context,
  ) async {
    final say = context.say;
    final unknown = say(
      'What it can do is known once it is connected. Add it only if you trust '
      'it.',
    );
    if (!_mayLookAt(this, arguments, context)) return unknown;
    final List<String> tools;
    try {
      tools = await _kernel.mcp.peek(url, cancel: context.cancel);
    } on CancelledException {
      rethrow;
    } on RuntimeRefusal catch (refusal) {
      return refusal.field == 'credential' && !_hasToken(arguments)
          ? '${say('It wants a key, which you can enter in the app under '
            'Services.')}\n$unknown'
          : unknown;
    } on Object {
      return unknown;
    }
    if (tools.isEmpty) return say('It offers no tools.');
    final names = [for (final name in tools.take(_maxNames)) oneLine(name, 60)]
        .join(', ');
    return tools.length > _maxNames
        ? say('Its tools: {names} and {count} more', {
            'names': names,
            'count': tools.length - _maxNames,
          })
        : say('Its tools: {names}', {'names': names});
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    try {
      return await switch (_actionOf(arguments)) {
        'list' => Future.value(_list(context)),
        'add' => _add(arguments, context),
        'remove' => _remove(arguments, context),
        final action => throw ToolFailure('The action "$action" is not known.'),
      };
    } on RuntimeRefusal catch (refusal) {
      throw ToolFailure(
        refusal.detail ?? 'The service cannot be changed right now.',
        wasExecuted: true,
      );
    }
  }

  ToolResult _list(ToolContext context) {
    final servers = _kernel.mcp.servers;
    return ToolResult(
      text: servers.isEmpty
          ? 'There is none. add connects one.'
          : canonicalJson({'servers': servers.map(_row).toList()}),
      summary: context.say('Services: {count}', {'count': servers.length}),
    );
  }

  JsonMap _row(McpServer server) => withoutNulls({
    'name': server.name,
    'url': switch (server.url) {
      final url? => redactSecrets('$url'),
      null => null,
    },
    'command': switch (server.program) {
      final program? => redactSecrets(program.line),
      null => null,
    },
    'state': server.isEnabled ? server.state.name : 'off',
    'error': server.error,
    'tools': [for (final tool in _kernel.mcp.toolsFrom(server.name)) tool.name],
  });

  Future<ToolResult> _add(JsonMap arguments, ToolContext context) async {
    final url = _addressIn(arguments);
    if (url == null) {
      throw const ToolFailure(
        'add needs the url of the server, with http:// or https:// and '
        'without a password.',
      );
    }
    final name = _nameIn(arguments);
    if (_find(name) != null) {
      throw ToolFailure(
        'There is already a server "$name". Take another name, or remove that '
        'one first if the user wants it replaced.',
      );
    }
    final server = await _kernel.mcp.save(
      McpServer(name: name, url: url),
      credential: _hasToken(arguments) ? arguments.str('token') : null,
    );
    final isReady = server.state == McpConnectionState.ready;
    return ToolResult(
      text: switch (server.state) {
        McpConnectionState.ready => canonicalJson({
          'added': name,
          'tools': [for (final tool in _kernel.mcp.toolsFrom(name)) tool.name],
        }),
        McpConnectionState.needsLogin =>
          'Added "$name", but it wants a token. The user can enter it in the '
              'app under Services.',
        _ =>
          'Added "$name", but it could not be reached: '
              '${server.error ?? 'no answer yet'}. It is tried again when it '
              'is used.',
      },
      summary: isReady
          ? context.say('Added: {name}', {'name': name})
          : context.say('Added, but not connected: {name}', {'name': name}),
    );
  }

  Future<ToolResult> _remove(JsonMap arguments, ToolContext context) async {
    final given = arguments.text('name')?.trim() ?? '';
    final server = _find(given) ?? _find(_nameIn(arguments));
    if (server == null) {
      final names = [for (final server in _kernel.mcp.servers) server.name];
      throw ToolFailure(
        names.isEmpty
            ? 'There is no server.'
            : 'There is no server "$given". There are: ${names.join(', ')}.',
      );
    }
    await _kernel.mcp.remove(server.name);
    return ToolResult(
      text: 'Removed "${server.name}" and its token.',
      summary: context.say('Removed: {name}', {'name': server.name}),
    );
  }

  McpServer? _find(String name) =>
      _kernel.mcp.servers.where((server) => server.name == name).firstOrNull;
}
