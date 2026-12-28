import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/catalog.dart';
import '../../api/channel.dart';
import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../files/content_type.dart';
import '../files/workspace_files.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'message_targets.dart';

/// `send_message`: writes to people through the messaging channels.
final class SendMessageTool extends Tool
    implements OwnerOnly, ExplainsAbsence, NamesTargets {
  SendMessageTool(this._kernel);

  static const int _maxFiles = 10;
  static const int _maxFileBytes = 50 * 1024 * 1024;

  final Kernel _kernel;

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
    final example = inUse.firstOrNull?.id ?? 'telegram';
    final descriptor = ToolDescriptor(
      name: 'send_message',
      description:
          'Send a message to somebody on a connected messenger'
          '${messengers.isEmpty ? '' : ' ($messengers)'}. Do not use it to '
          "answer in the current conversation. 'list' shows the messengers and "
          'chats.',
      parameters: schema({
        'action': oneOf(
          const ['send', 'list'],
          'What to do.',
          fallback: 'send',
        ),
        'target': text(
          "Who gets it: '$example:<chat id>', '$example:Ana', or only "
          "'$example' when it has one chat.",
        ),
        'message': text('The text, as Markdown.'),
        'files': list(
          text(),
          'Files of the workspace to attach.',
          max: _maxFiles,
        ),
      }),
      toolset: 'messaging',
      risk: ToolRisk.outbound,
      surfaces: const {
        Surface.app,
        Surface.client,
        Surface.directMessage,
        Surface.scheduled,
      },
    );
    _described = (messengers: messengers, descriptor: descriptor);
    return descriptor;
  }

  List<ChannelView> get _inUse => [
    for (final channel in _kernel.channels?.channels ?? const <ChannelView>[])
      if (channel.isConfigured && channel.isEnabled) channel,
  ];

  @override
  bool isAvailable(Principal principal) => absenceReason == null;

  @override
  String? get absenceReason =>
      _inUse.isEmpty ? 'No messaging channel is set up.' : null;

  @override
  ToolRisk riskOf(JsonMap arguments) =>
      arguments.str('action') == 'list' ? ToolRisk.read : ToolRisk.outbound;

  @override
  ArgumentNames namesIn(JsonMap arguments) => {
    'target': [namesOfTarget(_kernel, arguments.str('target') ?? '')],
  };

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) {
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
    if (arguments.str('action') == 'list') return _list(context);
    final target = arguments.text('target');
    if (target == null) throw const ToolFailure('A target is missing.');
    final message = arguments.str('message')?.trim() ?? '';
    final files = arguments.strings('files');
    if (message.isEmpty && files.isEmpty) {
      throw const ToolFailure('The message is empty.');
    }
    if (files.length > _maxFiles) {
      throw const ToolFailure('At most 10 files at a time.');
    }
    // Without the agent, exactly as in [describe]: what the user approved and
    // what is sent must be the same.
    final chat = resolveTarget(_kernel, target);
    final media = <MediaPart>[
      for (final path in files) await _attach(path, context),
    ];
    context.cancel.throwIfCancelled();
    final delivery = await _kernel.deliveries.enqueue(
      OutgoingMessage(target: chat.target, text: message, media: media),
      sessionId: context.sessionId,
    );
    final isWaiting =
        !(_kernel.channels?.canSend(chat.target.channel) ?? false);
    return ToolResult(
      text: switch (delivery.status) {
        DeliveryStatus.failed || DeliveryStatus.unknown =>
          'The message to ${chat.name} was not confirmed: '
              '${delivery.error ?? 'unknown error'}.',
        _ when isWaiting =>
          'The message to ${chat.name} is stored and goes out as soon as '
              '${chat.target.channel} is connected. Do not send it again.',
        _ => 'The message to ${chat.name} is on its way. Do not send it again.',
      },
      isError: delivery.status == DeliveryStatus.failed,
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

  Future<MediaPart> _attach(String path, ToolContext context) async {
    final files = WorkspaceFiles(context);
    final resolved = files.resolve(path);
    if (!files.exists(resolved)) throw ToolFailure('$path does not exist.');
    final bytes = files.read(resolved, maxBytes: _maxFileBytes);
    final name = files.relative(resolved).split('/').last;
    final attachment = await _kernel.media.import(
      Stream.value(bytes),
      name: name,
      mimeType:
          sniffImage(bytes) ??
          (isPdf(bytes)
              ? 'application/pdf'
              : looksBinary(bytes)
              ? 'application/octet-stream'
              : 'text/plain'),
    );
    return MediaPart(
      mimeType: attachment.mimeType,
      blob: attachment.blob,
      name: name,
    );
  }
}
