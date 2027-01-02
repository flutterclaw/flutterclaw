import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

import '../adapter/channel_event.dart';
import 'channel_rules.dart';

/// Who asked for a turn, and in which chat.
@immutable
final class ChatOrigin {
  const ChatOrigin({
    required this.target,
    required this.kind,
    required this.sender,
    this.isSpoken = false,
  });

  /// Where the answer goes.
  final DeliveryTarget target;

  /// Whether the sender recorded what they sent. Unknown after a restart.
  final bool isSpoken;
  final ChatKind kind;
  final SenderRef sender;

  String get channel => target.channel;
}

/// The principal a [sender] acts as. Only an account of the owner may approve,
/// and only in a direct chat: in a group others would read what is approved. What
/// the owner writes there still counts as theirs, by the id of the sender. A
/// stranger may do what anybody in a group may.
Principal principalOf(
  String channel,
  SenderRef sender,
  ChatKind kind,
  ChannelRules rules,
) => Principal(
  id: '$channel:${sender.id}',
  surface: kind == ChatKind.direct ? Surface.directMessage : Surface.group,
  label: shortLabel(sender),
  canApprove: kind == ChatKind.direct && rules.isOwner(sender),
  isOwnerInGroup: kind == ChatKind.group && rules.isOwner(sender),
);

String shortLabel(SenderRef sender) =>
    sender.name ?? sender.handle ?? sender.id;

/// `direct`, `group` or `stranger`, the words of the routing key. The runtime
/// lets nobody see or do more than in a group where the word is not `direct`.
String chatTypeOf(ChatKind kind) => kind.name;

/// Where the conversation of an agent in [chat] is.
ChatRoute chatRouteOf(String agentId, String channel, ChatRef chat) =>
    ChatRoute(
      agentId: agentId,
      channel: channel,
      type: chatTypeOf(chat.kind),
      chatId: chat.id,
      threadId: chat.threadId,
    );

/// The routing key of a chat.
String sessionKeyOf(String agentId, String channel, ChatRef chat) =>
    chatRouteOf(agentId, channel, chat).key;

/// Remembers which chat each prompt came from until its turn is over.
///
/// The runtime keeps where an answer goes to itself. For turns that continue
/// after a restart the chat is read from the session, which leaves out only
/// which message is being answered.
final class ChatOrigins {
  ChatOrigins(
    this._runtime, {
    required this._isChannel,
    required this._aliasesOf,
  });

  /// Prompts taken out of the queue never report an end.
  static const int _limit = 200;

  final ClawRuntime _runtime;
  final bool Function(String source) _isChannel;

  /// The other ids of a sender. The settings may name them by one of those.
  final Set<String> Function(String channel, String sender) _aliasesOf;

  /// By principal and submission id.
  final Map<(String, String), ChatOrigin> _known = {};

  /// Call it before the prompt is submitted: its turn can begin at once.
  void note(ChatOrigin origin, {required String submissionId}) {
    if (_known.length >= _limit) _known.remove(_known.keys.first);
    _known[('${origin.channel}:${origin.sender.id}', submissionId)] = origin;
  }

  void forget(Admission admission) =>
      _known.remove((admission.principalId, admission.submissionId));

  /// Whether [session] is a chat of a channel.
  bool isChat(SessionRecord session) =>
      session.chatId != null && _isChannel(session.source);

  /// Null when the prompt did not come from a chat, for example because the
  /// owner continues the conversation in the app.
  ChatOrigin? of(Admission admission) {
    if (_known[(admission.principalId, admission.submissionId)]
        case final origin?) {
      return origin;
    }
    final session = _runtime.sessions.find(admission.sessionId);
    if (session == null || !isChat(session)) return null;
    final prefix = '${session.source}:';
    if (!admission.principalId.startsWith(prefix)) return null;
    final sender = admission.principalId.substring(prefix.length);
    return ChatOrigin(
      target: DeliveryTarget(
        channel: session.source,
        chatId: session.chatId!,
        threadId: session.threadId,
      ),
      kind: ChatKind.values.asNameMap()[session.chatType] ?? ChatKind.group,
      sender: _senderOf(session.source, sender, session.contactName),
    );
  }

  SenderRef _senderOf(String channel, String id, String? name) =>
      SenderRef(id: id, name: name, aliases: _aliasesOf(channel, id));

  /// Where the one whom [prompt] is for can answer it: the chat of the turn that
  /// asks, or the one that work beside it reports to. Null when the work did not
  /// come from a chat.
  ChatOrigin? asking(OpenPrompt prompt) {
    final origin = prompt.origin;
    if (origin == null) return null;
    final PromptOrigin(:asker, :reportsTo, :helpersTask) = origin;
    if (helpersTask == null) {
      final running = _runtime.sessions
          .snapshot(prompt.sessionId, messageLimit: 0)
          .pending
          .where((admission) => admission.status == AdmissionStatus.started)
          .firstOrNull;
      final own = running == null ? null : of(running);
      if (own != null) return own;
    }
    if (reportsTo == null || !_isChannel(reportsTo.channel)) return null;
    final prefix = '${reportsTo.channel}:';
    // Work of the owner in the app can report to a chat as well. That is asked
    // in the app.
    if (!asker.id.startsWith(prefix)) return null;
    return ChatOrigin(
      target: reportsTo,
      kind: asker.surface == Surface.directMessage
          ? ChatKind.direct
          : ChatKind.group,
      sender: _senderOf(
        reportsTo.channel,
        asker.id.substring(prefix.length),
        asker.label,
      ),
    );
  }

  /// What [prompt] is about, when the chat that is asked talks about something
  /// else: the task of a helper, or the chat that `/bg` began. Null for the
  /// conversation of the chat itself.
  String? taskBeside(OpenPrompt prompt) {
    if (prompt.origin?.helpersTask case final task?) return task;
    final session = _runtime.sessions.find(prompt.sessionId);
    return session == null || isChat(session) ? null : session.title ?? '';
  }
}

/// `channels.<id>` as written in the configuration.
JsonMap settingsIn(ConfigSnapshot config, String channel) =>
    config.values.object('channels')?.object(channel) ?? const {};
