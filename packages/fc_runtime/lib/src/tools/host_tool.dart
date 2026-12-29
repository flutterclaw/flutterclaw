import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/host.dart';
import '../api/principal.dart';
import '../api/tool.dart';
import 'text_window.dart';
import 'tool_traits.dart';

final Logger _log = Logger('fc.tools');

/// A tool the platform side runs, such as the camera or the calendar.
final class HostToolAdapter extends Tool
    implements
        ExplainsAbsence,
        HasVariableRisk,
        HasVariableNeeds,
        LooksUpCalls,
        MayBeOwnerOnly,
        OpensAddresses,
        UsesNamedThings {
  HostToolAdapter(
    this.tool,
    this._provider, {
    this._patience = const Duration(seconds: 3),
  });

  final HostTool tool;
  final HostToolProvider _provider;

  /// How long the platform may take to describe a call, with the user waiting
  /// for the card.
  final Duration _patience;

  @override
  ToolDescriptor get descriptor => tool.descriptor;

  @override
  bool isAvailable(Principal principal) => tool.isAvailable;

  @override
  String? get absenceReason => tool.isAvailable ? null : tool.unavailableReason;

  @override
  bool get isOwnerOnly => tool.isOwnerOnly;

  @override
  String? get namingAction => tool.namingAction;

  @override
  ToolRisk get lowestRisk => [
    descriptor.risk,
    ...tool.actionRisks.values,
  ].reduce((a, b) => a.index <= b.index ? a : b);

  @override
  ToolRisk riskOf(JsonMap arguments) =>
      tool.actionRisks[arguments.str('action')] ?? descriptor.risk;

  HostAction? _actionOf(JsonMap arguments) =>
      tool.actions[arguments.str('action')];

  @override
  bool needsForegroundFor(JsonMap arguments) =>
      _actionOf(arguments)?.needsScreen ?? descriptor.needsForeground;

  @override
  bool hasUntrustedOutputFor(JsonMap arguments) =>
      _actionOf(arguments)?.hasUntrustedOutput ?? descriptor.hasUntrustedOutput;

  @override
  bool isParallelSafeFor(JsonMap arguments) =>
      _actionOf(arguments)?.isParallelSafe ?? descriptor.isParallelSafe;

  @override
  List<WebRequest> requestsOf(JsonMap arguments) => [
    // An action that only changes something on the phone opens no address.
    if (arguments.str(tool.addressArgument ?? '') case final text?
        when text.trim().isNotEmpty &&
            const {
              ToolRisk.read,
              ToolRisk.outbound,
            }.contains(riskOf(arguments)))
      switch (_addressIn(text)) {
        final address? => WebRequest(address),
        // The phone may see an address in it all the same.
        null => WebRequest(null, additions: [text]),
      },
    if (arguments.str(tool.pageTextArgument ?? '') case final text?
        when text.trim().isNotEmpty)
      WebRequest.inPage(text),
  ];

  /// With all that a page can read of its address, also behind the `#`.
  static Uri? _addressIn(String text) {
    final trimmed = text.trim();
    final hasScheme = RegExp(
      '^[a-z][a-z0-9+.-]*:(?!\\d)',
      caseSensitive: false,
    ).hasMatch(trimmed);
    final address = Uri.tryParse(hasScheme ? trimmed : 'https://$trimmed');
    return address == null || address.host.isEmpty ? null : address;
  }

  /// The arguments as they are. Only the platform knows what an "always" can
  /// sensibly cover, so without it there is none.
  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    final action = arguments.str('action');
    return ToolActionSummary(
      action: [
        if (action == null) name else '$name: $action',
        for (final MapEntry(:key, :value) in arguments.entries)
          if (key != 'action' && value != null)
            '${oneLine(key, 100)}: '
                '${movedIn(value is String ? value : canonicalJson(value), say: say)}',
      ].join('\n'),
      explanation: say('Uses a tool of this phone.'),
      facts: ActionFacts(operation: action),
    );
  }

  @override
  bool get looksUpScope => true;

  @override
  Future<ToolActionSummary> lookUp(
    JsonMap arguments,
    ToolContext context,
  ) async {
    final token = context.cancel.child();
    try {
      final call = HostToolCall(
        name: name,
        arguments: arguments,
        context: ToolContext(
          agentId: context.agentId,
          sessionId: context.sessionId,
          callId: context.callId,
          turnId: context.turnId,
          principal: context.principal,
          workspace: context.workspace,
          cancel: token,
          say: context.say,
        ),
      );
      return await token.race(_provider.describe(call)).timeout(_patience);
    } on CancelledException {
      context.cancel.throwIfCancelled();
    } on TimeoutException {
      _log.info('$name took too long to describe a call');
    } on Object catch (error, stack) {
      _log.warning('$name could not describe a call', error, stack);
    } finally {
      token
        ..cancel('described')
        ..dispose();
    }
    return describe(arguments, context.say);
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) => _provider
      .run(HostToolCall(name: name, arguments: arguments, context: context));
}
