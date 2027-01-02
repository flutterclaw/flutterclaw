import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../api/channel.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../../services/delivery/owners_chat.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'chat_messages.dart';
import 'message_changes.dart';
import 'message_files.dart';
import 'message_targets.dart';

/// `send_message`: writes to people through the messaging channels, and changes
/// what stands there.
final class SendMessageTool extends Tool
    implements
        OwnerOnly,
        ExplainsAbsence,
        NamesTargets,
        WorksInPart,
        TakesShortCalls,
        HasRiskByPlace,
        NamesRecipients,
        HasVariableTrust {
  SendMessageTool(this._kernel);

  /// How long the agent waits to hear what became of a message. That somebody
  /// is not there is known within a moment.
  static const Duration _patience = Duration(seconds: 15);

  /// Messengers in which a person is a phone number.
  static const Set<String> _withNumbers = {'whatsapp', 'signal'};

  final Kernel _kernel;
  late final MessageChanges _changes = MessageChanges(_kernel);
  late final MessageFiles _files = MessageFiles(_kernel);

  ({String messengers, ToolDescriptor descriptor})? _described;

  /// Names the messengers in use, because the agent would offer others.
  @override
  ToolDescriptor get descriptor {
    final inUse = _inUse;
    final messengers = inUse.map((channel) => channel.name).join(', ');
    final known = _described;
    if (known != null && known.messengers == messengers) {
      return known.descriptor;
    }
    if (inUse.isEmpty) {
      _described = (messengers: messengers, descriptor: _onlyAttaches);
      return _onlyAttaches;
    }
    final example = inUse.first.id;
    final withNumbers = [
      for (final channel in inUse)
        if (_withNumbers.contains(channel.id)) channel,
    ];
    final descriptor = ToolDescriptor(
      name: 'send_message',
      description:
          'Send a message to somebody on a connected messenger '
          '($messengers). Do not use it to '
          'answer in the current conversation. To give the person you are '
          'talking with a file, such as a photo you took or a document, use '
          "'attach' with 'files': they go with your answer, also while the app "
          'is closed. '
          '${withNumbers.isEmpty ? '' : _numberHelp(withNumbers)}'
          "'list' shows the messengers and "
          'chats, and with a target the latest messages there with their ids. '
          "'react' puts an emoji on a message of somebody else, by default the "
          "one you are answering. 'edit' and 'delete' change a message that you "
          'sent.',
      parameters: schema({
        'action': oneOf(
          const ['send', 'attach', 'list', 'react', 'edit', 'delete'],
          'What to do.',
          fallback: 'send',
        ),
        'target': text(
          "Who gets it: '$example:<chat id>', '$example:Ana', or only "
          "'$example' when it has one chat.",
        ),
        'message': text('The text, as Markdown. The new one for edit.'),
        'message_id': text(
          'For react, edit and delete: an id from list or from sending.',
        ),
        'reaction': text('One emoji. Empty takes the reaction away.'),
        'files': list(
          text(),
          'Files of the workspace to attach.',
          max: MessageFiles.most,
        ),
      }),
      toolset: 'messaging',
      risk: ToolRisk.outbound,
      surfaces: _surfaces,
    );
    _described = (messengers: messengers, descriptor: descriptor);
    return descriptor;
  }

  static const Set<Surface> _surfaces = {
    Surface.app,
    Surface.client,
    Surface.directMessage,
    Surface.scheduled,
  };

  /// What is left without a messenger: a file goes with the answer, wherever
  /// that is read. The action is no choice of one, so that a call of another is
  /// told what is missing and not that there is no such action.
  static final ToolDescriptor _onlyAttaches = ToolDescriptor(
    name: 'send_message',
    description:
        'Give the person you are talking with a file, such as a document you '
        "wrote or a photo you took: with 'attach' and 'files' they go with your "
        'answer, also while the app is closed. No messenger is connected, so it '
        'cannot write to anybody else.',
    parameters: schema({
      'action': text("Always 'attach'."),
      'files': list(
        text(),
        'Files of the workspace to attach.',
        max: MessageFiles.most,
      ),
    }),
    toolset: 'messaging',
    risk: ToolRisk.outbound,
    surfaces: _surfaces,
  );

  static String _numberHelp(List<ChannelView> messengers) =>
      'You can also write to somebody new on '
      '${messengers.map((channel) => channel.name).join(' and ')}: the target '
      'is their phone number with the country code, such as '
      "'${messengers.first.id}:+34600000000'. When you know only a name, look "
      'for the number in the contacts of the phone, and ask if several people '
      'fit. The answer says when a number is not there. ';

  List<ChannelView> get _inUse => [
    for (final channel in _kernel.channels?.channels ?? const <ChannelView>[])
      if (channel.isConfigured && channel.isEnabled) channel,
  ];

  /// Files for nobody else can only be for the one who reads the answer.
  @override
  JsonMap wholeCall(JsonMap arguments) =>
      arguments.text('action') == null &&
          arguments.text('target') == null &&
          arguments.text('message') == null &&
          arguments.strings('files').isNotEmpty
      ? {...arguments, 'action': 'attach'}
      : arguments;

  @override
  String? get absenceReason =>
      _inUse.isEmpty ? 'No messaging channel is set up.' : null;

  @override
  String? missingFor(JsonMap arguments) =>
      arguments.str('action') == 'attach' ? null : absenceReason;

  @override
  ToolRisk riskOf(JsonMap arguments) => switch (arguments.str('action')) {
    'list' => ToolRisk.read,
    // It goes where the answer goes, like the words of the answer.
    'attach' => ToolRisk.write,
    _ => ToolRisk.outbound,
  };

  /// What it does in the chat it answers in counts like the answer itself. That
  /// it stays there, [MessageChanges] makes sure of.
  @override
  ToolRisk riskHere(JsonMap arguments, ToolContext context) =>
      MessageChanges.actOf(arguments) != null &&
          context.principal.rulesOf == Surface.directMessage
      ? ToolRisk.write
      : riskOf(arguments);

  /// The messages of a chat are the words of other people too.
  @override
  bool returnsUntrustedText(JsonMap arguments, ToolResult result) =>
      arguments.str('action') == 'list' && arguments.text('target') != null;

  @override
  ArgumentNames namesIn(JsonMap arguments) => {
    if (arguments.str('action') != 'attach')
      'target': [
        namesOfTarget(
          _kernel,
          MessageChanges.actOf(arguments) == null
              ? arguments.str('target') ?? ''
              : _changes.named(arguments)?.chat.address ?? '',
        ),
      ],
  };

  @override
  String? strangeRecipient(JsonMap arguments, ChosenRecipients chosen) {
    final KnownChat chat;
    final said = arguments.str('target')?.trim() ?? '';
    if (MessageChanges.actOf(arguments) != null) {
      final message = _changes.named(arguments);
      if (message == null) return null;
      chat = message.chat;
    } else {
      try {
        chat = resolveTarget(_kernel, said);
      } on ToolFailure {
        // Nobody gets it. Running the tool explains what is wrong with it.
        return null;
      }
    }
    final KnownChat(:target, :name) = chat;
    final results = chosen.resultsGoTo;
    if (target.channel == results?.channel &&
            target.chatId == results?.chatId ||
        isLetIn(_kernel, target)) {
      return null;
    }
    final ids = {
      target.chatId,
      // As the agent wrote it, unless that is only the name of the chat.
      if (said.split(':').skip(1).join(':').trim() case final id
          when id.toLowerCase() != name.trim().toLowerCase())
        id,
    };
    final number = target.chatId.split('@').first;
    if (ids.any(chosen.names) ||
        // The others choose their names. Somebody could be called "News".
        chosen.names('${target.channel}:$name') ||
        _withNumbers.contains(target.channel) &&
            {
              number,
              ...ids,
            }.where(_isNumber.hasMatch).any(chosen.namesNumber)) {
      return null;
    }
    return 'this routine can only write to the chat its results go to, to the '
        'user, to people and groups that are let in, and to whoever its task '
        'names. ${chat.label} is none of them. The user can let them in, or '
        'write ${chat.address} into the task, on the page of the routine.';
  }

  static final RegExp _isNumber = RegExp(r'^\+?[\d ()./-]+$');

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
    if (MessageChanges.actOf(arguments) case final act?) {
      return _changes.describe(act, arguments, say);
    }
    if (arguments.str('action') == 'attach') {
      final names = oneLine(arguments.strings('files').join(', '), 1000);
      return ToolActionSummary(
        action: say('Files: {names}', {'names': names}),
        explanation: say('Sends files with the answer.'),
      );
    }
    final target = arguments.str('target') ?? '';
    KnownChat? chat;
    try {
      chat = resolveTarget(_kernel, target);
    } on ToolFailure {
      // Running the tool explains what is wrong with it.
    }
    final files = arguments.strings('files');
    final name = chat?.label ?? oneLine(target, 200);
    final message = arguments.str('message') ?? '';
    // The files come first, because the message can have any lines.
    String withFiles(String message) => [
      if (files.isNotEmpty)
        say('Files: {names}', {'names': oneLine(files.join(', '), 1000)}),
      message,
    ].join('\n');
    return ToolActionSummary(
      action: [
        say('To: {name}', {'name': name}),
        withFiles(middleCut(message, 6000, say: say)),
      ].join('\n'),
      explanation: say('Sends a message to somebody.'),
      scope: chat?.address,
      scopeLabel: chat == null
          ? null
          : say('sending messages to {name}', {'name': name}),
      facts: ActionFacts(
        operation: arguments.str('action') ?? 'send',
        content: withFiles(message),
        recipients: [if (name.isNotEmpty) name],
        canBeUndone: false,
      ),
    );
  }

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    if (MessageChanges.actOf(arguments) case final act?) {
      return _changes.run(act, arguments, context);
    }
    if (arguments.str('action') == 'list') {
      return switch (arguments.text('target')) {
        final target? => _listChat(target, context),
        null => _list(context),
      };
    }
    if (arguments.str('action') == 'attach') {
      return _files.withAnswer(arguments.strings('files'), context);
    }
    final target = arguments.text('target');
    if (target == null) throw const ToolFailure('A target is missing.');
    final message = arguments.str('message')?.trim() ?? '';
    final files = arguments.strings('files');
    if (message.isEmpty && files.isEmpty) {
      throw const ToolFailure('The message is empty.');
    }
    if (files.length > MessageFiles.most) {
      throw const ToolFailure('At most 10 files at a time.');
    }
    // Without the agent, exactly as in [describe]: what the user approved and
    // what is sent must be the same.
    final chat = resolveTarget(_kernel, target);
    final media = <MediaPart>[
      for (final path in files) await _files.attach(path, context),
    ];
    context.cancel.throwIfCancelled();
    final delivery = await _kernel.deliveries.enqueue(
      // Whatever asks for permission has done so before this runs.
      OutgoingMessage(
        target: chat.target,
        text: message,
        media: media,
        isApproved: true,
      ),
      sessionId: context.sessionId,
    );
    final outcome = await context.cancel.race(
      _kernel.deliveries.outcomeOf(delivery.id, within: _patience),
    );
    if (outcome == null) {
      return const ToolResult.error('The user stopped this. Do not repeat it.');
    }
    final isWaiting =
        !(_kernel.channels?.canSend(chat.target.channel) ?? false);
    return ToolResult(
      text: switch (outcome.status) {
        DeliveryStatus.failed =>
          'The message to ${chat.name} was not sent: '
              '${outcome.error ?? 'unknown error'}',
        DeliveryStatus.unknown =>
          'The message to ${chat.name} was not confirmed and may have arrived: '
              '${outcome.error ?? 'unknown error'} Do not send it again.',
        DeliveryStatus.sent =>
          'The message to ${chat.name} was sent. '
              'Its id for edit and delete: ${ChatMessages.idOf(outcome)}.',
        _ when isWaiting =>
          'The message to ${chat.name} is stored and goes out as soon as '
              '${chat.target.channel} is connected. Do not send it again.',
        _ =>
          'The message to ${chat.name} is on its way. Do not send it again. '
              'Its id for edit and delete: ${ChatMessages.idOf(delivery)}.',
      },
      isError: outcome.status == DeliveryStatus.failed,
      summary: context.say('Message to {name}', {'name': chat.name}),
      data: {'delivery_id': delivery.id, 'target': chat.address},
    );
  }

  ToolResult _list(ToolContext context) {
    final channels = _kernel.channels?.channels ?? const <ChannelView>[];
    final chats = knownChats(_kernel).take(50);
    return ToolResult(
      text: [
        'Channels: ${channels.where((channel) => channel.isEnabled).map((channel) => '${channel.id} (${channel.state})').join(', ')}',
        if (chats.isEmpty) 'No chats yet.' else 'Chats:',
        for (final chat in chats)
          '- ${chat.address}: ${oneLine(chat.name, 80)}',
      ].join('\n'),
      summary: context.say('Looked at the chats'),
    );
  }

  ToolResult _listChat(String target, ToolContext context) {
    final chat = resolveTarget(_kernel, target, agentId: context.agentId);
    if (context.principal.rulesOf == Surface.directMessage) {
      final session = _kernel.sessions.find(context.sessionId ?? '');
      final here = session == null ? null : chatOf(session);
      if (here == null || addressOf(here) != chat.address) {
        throw const ToolFailure(
          'From here you can only look at the chat you are answering.',
        );
      }
    }
    final messages = ChatMessages(_kernel)
        .latest(chat, agentId: context.agentId);
    return ToolResult(
      text: [
        if (messages.isEmpty)
          'No messages of ${chat.address} are known.'
        else
          'Latest messages of ${chat.address}, oldest first:',
        for (final message in messages)
          '- ${message.id} (${message.isOwn ? 'yours' : 'theirs'}): '
              '${oneLine(message.text, 200)}',
      ].join('\n'),
      summary: context.say('Looked at the chats'),
    );
  }
}
