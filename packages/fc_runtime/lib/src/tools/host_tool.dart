import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/host.dart';
import '../api/principal.dart';
import '../api/tool.dart';
import 'chat_reminder_calls.dart';
import 'net/safe_http.dart';
import 'text_window.dart';
import 'tool_failure.dart';
import 'tool_traits.dart';
import 'web/download.dart';
import 'web/web_page.dart';
import 'words_of_user.dart';

final Logger _log = Logger('fc.tools');

/// A tool the platform side runs, such as the camera or the calendar.
final class HostToolAdapter extends Tool
    implements
        ExplainsAbsence,
        HasVariableRisk,
        HasVariableNeeds,
        LooksUpCalls,
        MayBeDecidedOnPhone,
        MayBeOwnerOnly,
        MayLackRecipient,
        NamesRecipients,
        NeedsConsent,
        OpensAddresses,
        ReachesSites,
        UsesNamedThings {
  HostToolAdapter(
    this.tool,
    this._provider, {
    this._http,
    this._isMetered,
    this._words,
    this._reminders,
    this._patience = const Duration(seconds: 3),
  });

  final HostTool tool;
  final HostToolProvider _provider;

  /// For [HostTool.download]; a tool without one needs neither.
  final SafeHttp? _http;
  final bool Function()? _isMetered;

  /// For [HostTool.wordsOfUser].
  final WordsOfUser? _words;

  /// For [HostTool.setsReminders].
  final ChatReminderCalls? _reminders;

  ChatReminderCalls? get _inChat => tool.setsReminders ? _reminders : null;

  String? _messengerOf(ToolContext context) {
    final chat = _inChat?.chatFor(context);
    return chat == null ? null : _inChat!.nameOf(chat);
  }

  /// The address this call wants downloaded, or null.
  String? _downloadOf(JsonMap arguments) => switch (tool.download) {
    final download? => arguments.text(download.address)?.trim(),
    null => null,
  };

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
  bool needsConsent(JsonMap arguments) =>
      tool.askedEachTime.contains(arguments.str('action'));

  @override
  bool mayBeDecidedOnPhone(JsonMap arguments) =>
      tool.mayBeDecidedOnPhone.contains(arguments.str('action'));

  /// The arguments as the phone gets them. What the user wrote is added only
  /// here, so that no stored call holds it.
  JsonMap _handedOver(JsonMap arguments, ToolContext context) {
    final wanted = tool.wordsOfUser;
    if (wanted == null || arguments.str('action') != wanted.action) {
      return arguments;
    }
    final words = _words?.find(
      context,
      after: arguments.text(wanted.after) ?? '',
      before: arguments.text(wanted.before),
    );
    return {
      for (final MapEntry(:key, :value) in arguments.entries)
        if (key != wanted.into) key: value,
      wanted.into: ?words,
    };
  }

  @override
  ToolRisk get lowestRisk => [
    descriptor.risk,
    ...tool.actionRisks.values,
  ].reduce((a, b) => a.index <= b.index ? a : b);

  @override
  ToolRisk riskOf(JsonMap arguments) {
    final risk = tool.actionRisks[arguments.str('action')] ?? descriptor.risk;
    // A download puts a file into the workspace.
    return _downloadOf(arguments) != null && risk.index < ToolRisk.write.index
        ? ToolRisk.write
        : risk;
  }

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
    if (webUrlIn(_downloadOf(arguments)) case final address?)
      WebRequest(address),
  ];

  @override
  String? strangeRecipient(JsonMap arguments, ChosenRecipients chosen) {
    final recipient = tool.recipients[arguments.str('action') ?? ''];
    if (recipient == null) {
      return '$name does this no more in this run: nobody can look at what it '
          'would do.';
    }
    final said = arguments.str(recipient.argument)?.trim() ?? '';
    // Running the tool explains what is wrong with it.
    if (said.isEmpty) return null;
    final address = _addressIn(said);
    final shown = oneLine(said, 200);
    const where = 'on the page of the routine.';
    final orWrite = addressOf(arguments) == null
        ? 'write'
        : 'allow the site for this routine or write';
    switch (recipient.kind) {
      case HostRecipientKind.address:
        if (address == null ? chosen.names(said) : chosen.gives(address)) {
          return null;
        }
        return '$name can only use addresses that stand in the task of this '
            'routine, and sites the user has allowed for good. $shown is none '
            'of them. The user can $orWrite the whole address into the task, '
            '$where';
      case HostRecipientKind.source:
        if (address != null && chosen.isWritten(address)) return null;
        return '$name can only use addresses that stand in the task of this '
            'routine, on a page or in a search result of this run. $shown does '
            'not. The user can $orWrite the whole address into the task, '
            '$where';
      case HostRecipientKind.site:
        final host = _hostOf(address);
        final isNever = _isNever(recipient, address);
        if (address != null &&
            !isNever &&
            chosen.gives(
              Uri(
                scheme: 'https',
                host: host,
                port: address.hasPort ? address.port : null,
                path: '/',
              ),
            )) {
          return null;
        }
        return isNever
            ? '$name does nothing on $shown in a routine.'
            : '$name can only use sites of which an address stands in the task '
                  'of this routine, and sites the user has allowed for good. '
                  '$shown is none of them. The user can $orWrite its address '
                  'into the task, $where';
      case HostRecipientKind.name:
        if (chosen.names(said)) return null;
        return '$name can only use what the task of this routine names. $shown '
            'is not in it. The user can write the name into the task, $where';
    }
  }

  static String _hostOf(Uri? address) =>
      (address?.host ?? '').toLowerCase().replaceFirst(RegExp(r'\.$'), '');

  static bool _isNever(HostRecipient recipient, Uri? address) {
    final host = _hostOf(address);
    return recipient.never.any(
      (name) => host == name || host.endsWith('.$name'),
    );
  }

  @override
  bool lacksRecipient(JsonMap arguments) {
    final recipient = tool.recipients[arguments.str('action') ?? ''];
    return recipient == null ||
        recipient.never.isNotEmpty &&
            _isNever(
              recipient,
              _addressIn(arguments.str(recipient.argument) ?? ''),
            );
  }

  @override
  Uri? addressOf(JsonMap arguments) {
    final recipient = tool.recipients[arguments.str('action') ?? ''];
    if (recipient == null || recipient.kind == HostRecipientKind.name) {
      return null;
    }
    final url = webUrlIn(
      _addressIn(arguments.str(recipient.argument) ?? '')?.toString(),
    );
    return url == null || _isNever(recipient, url) ? null : url;
  }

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
        arguments: _handedOver(arguments, context),
        messenger: _messengerOf(context),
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
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final address = _downloadOf(arguments);
    if (address == null) return _run(arguments, context);
    final (address: from, path: into) = tool.download!;
    if (arguments.text(into) != null) {
      throw ToolFailure('Give either "$from" or "$into", not both.');
    }
    final saved = await downloadInto(
      _http ?? (throw StateError('$name has no way to download')),
      context,
      parseWebUrl(address),
      isMetered: _isMetered?.call() ?? false,
    );
    final result = await _run({
      for (final MapEntry(:key, :value) in arguments.entries)
        if (key != from) key: value,
      into: saved.path,
    }, context);
    return ToolResult(
      text:
          'Saved as ${saved.path}. Use that as "$into" from now on.\n\n'
          '${result.text}',
      isError: result.isError,
      media: result.media,
      isForUser: result.isForUser,
      summary: result.summary,
      data: result.data,
    );
  }

  Future<ToolResult> _run(JsonMap arguments, ToolContext context) {
    Future<ToolResult> onPhone() => _provider.run(
      HostToolCall(
        name: name,
        arguments: _handedOver(arguments, context),
        context: context,
        messenger: _messengerOf(context),
      ),
    );
    return _inChat?.run(arguments, context, onPhone) ?? onPhone();
  }
}
