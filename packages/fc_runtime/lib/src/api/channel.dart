import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'catalog.dart';
import 'channel_linking.dart';
import 'message_change.dart';
import 'prompt.dart';
import 'refusal.dart';

/// Something to send through a messaging channel, or to change there.
@immutable
final class OutgoingMessage {
  const OutgoingMessage({
    required this.target,
    this.text = '',
    this.media = const [],
    this.isSilent = false,
    this.change,
    this.isApproved = false,
    this.isByApp = false,
    this.onlyFor,
  });

  final DeliveryTarget target;

  /// Markdown. Each channel converts it to what it supports and splits it.
  final String text;
  final List<MediaPart> media;

  /// Without sound on the receiving side.
  final bool isSilent;

  /// What happens to a message that is there already. Null for a new one. Only
  /// an edit has a [text] too, and nothing has [media].
  final MessageChange? change;

  /// Whether the owner has agreed that this goes to [target]: on a card, with a
  /// rule or a setting of theirs, or when they set a routine up. Their own number
  /// writes without it only to people who may write to the agent.
  final bool isApproved;

  /// Whether these are words of the app itself, such as what a command answers.
  /// No agent has said them and nobody else wrote them, so no conversation is
  /// told of them.
  final bool isByApp;

  /// The id of the one person in a group who is to see it, where the messenger
  /// can do that. Such a message has no files and does not last.
  final String? onlyFor;
}

/// What a channel said about a message.
@immutable
sealed class SendOutcome {
  const SendOutcome();
}

final class SendSucceeded extends SendOutcome {
  const SendSucceeded(this.externalIds);

  /// Ids of the messages on the channel; a long text becomes several. For a
  /// reaction, the sign that stands there now, which can be another one than was
  /// asked for.
  final List<String> externalIds;
}

/// Certainly not sent, but it can be tried again.
final class SendDeferred extends SendOutcome {
  const SendDeferred(this.reason, {this.retryAfter});

  final String reason;

  /// What the channel asked for, when it did.
  final Duration? retryAfter;
}

/// Certainly not sent, and trying again would not help: the chat is gone or the
/// bot was blocked.
final class SendRefused extends SendOutcome {
  const SendRefused(this.reason);

  final String reason;
}

/// The connection broke after the message went out. It may have arrived.
final class SendUncertain extends SendOutcome {
  const SendUncertain(this.reason);

  final String reason;
}

enum DeliveryStatus {
  /// Stored; it is sent as soon as the channel is connected.
  pending,
  sending,
  sent,

  /// Refused by the channel, or given up after several attempts.
  failed,

  /// It may have arrived. It is never sent again by itself.
  unknown,
}

/// An entry of the delivery ledger.
@immutable
final class Delivery {
  const Delivery({
    required this.id,
    required this.message,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.sessionId,
    this.admissionId,
    this.attempts = 0,
    this.nextAttemptAt,
    this.externalIds = const [],
    this.error,
  });

  final String id;
  final OutgoingMessage message;
  final DeliveryStatus status;
  final String? sessionId;
  final String? admissionId;
  final int attempts;
  final DateTime? nextAttemptAt;
  final List<String> externalIds;
  final String? error;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// Somebody unknown who wrote to the agent, or a group it was added to, waiting
/// for the owner's decision.
@immutable
final class SenderRequest {
  const SenderRequest({
    required this.id,
    required this.channel,
    required this.senderId,
    required this.code,
    required this.createdAt,
    this.senderName,
    this.senderHandle,
    this.isGroup = false,
    this.mayBeOwner = false,
    this.isAnswered = false,
    this.wasAsked = false,
    this.preview = '',
    this.sentAt,
  });

  /// How long somebody waits for the decision.
  static const Duration keptFor = Duration(days: 7);

  /// How many wait in one channel. More would let strangers fill the list of
  /// the owner.
  static const int maxWaiting = 3;

  final String id;
  final String channel;

  /// The sender, or the chat when [isGroup].
  final String senderId;

  /// Also shown to the sender, so that the owner can tell two people with the
  /// same name apart.
  final String code;
  final String? senderName;

  /// What others write to reach them, such as `@ana`, where there is one.
  final String? senderHandle;
  final bool isGroup;

  /// Whether the owner has not said which account of that messenger is theirs, so
  /// that this can be the one.
  final bool mayBeOwner;

  /// Whether they get answers already. Then nothing is asked but whether they are
  /// the owner.
  final bool isAnswered;

  /// Whether the owner was asked before if this is them, and had not answered
  /// when somebody else took the place. The app shows it and does not notify
  /// again.
  final bool wasAsked;

  /// Start of what they wrote. Untrusted.
  final String preview;

  /// When they wrote it, as the messenger shows it to them too. With what they
  /// wrote it tells the owner whether it is in their own chat.
  final DateTime? sentAt;
  final DateTime createdAt;
}

/// A group that the account of a channel is in.
@immutable
final class ChannelGroup {
  const ChannelGroup({
    required this.id,
    required this.title,
    required this.members,
  });

  final String id;

  /// Empty when it has none.
  final String title;
  final int members;
}

/// The messaging channels, as seen by the runtime and the gateways. Implemented
/// by `fc_channels`.
///
/// Incoming messages take the other direction: a channel submits them as
/// prompts, with the message id as submission id. Once the admission is on disk
/// the channel may acknowledge the message to the other side; receiving it again
/// changes nothing.
abstract interface class ChannelHub {
  List<ChannelView> get channels;

  /// Emits when [channels] or [requests] change.
  Stream<void> get changes;

  /// Whether messages can go out right now.
  bool canSend(String channel);

  /// Sends one message, once. The delivery ledger of the runtime calls this and
  /// takes care of retries.
  Future<SendOutcome> send(OutgoingMessage message, {CancelToken? cancel});

  /// The chat that [text] means on [channel], and what to call it, where people
  /// can be named in several ways, such as by their phone number in any form.
  /// Null for something else, and where only the messenger has ids.
  ({String id, String name})? chatMeant(String channel, String text);

  /// Every id by which [people] are known on [channel], with those of their
  /// private chats. The settings may name somebody by another id than the one
  /// they write under, such as their number. Their messages have told what
  /// belongs together, also those from before a restart. An id is of nobody but
  /// whoever wrote with it last.
  ///
  /// Without [people] it is about the owner, as the rules for who may write
  /// there know them. Null for a channel that does not exist.
  Set<String>? idsOf(String channel, {Set<String>? people});

  /// The groups that the account of [channel] is in, for a messenger that can
  /// say it. Refused with `execution_not_ready` while it is not connected.
  Future<List<ChannelGroup>> groupsOf(String channel);

  /// Settings of a channel, without secrets.
  JsonMap settingsOf(String channel);

  /// Checks settings and secrets with the service, stores them and reconnects.
  /// What is not mentioned stays as it is, and so does a secret with an empty
  /// text. Null removes a setting or a secret.
  ///
  /// With [canWait] they are stored as well when the service cannot be asked now.
  /// The channel is turned on then and connects by itself when it can. What the
  /// service refuses is not stored in any case.
  Future<ChannelView> configure(
    String channel, {
    JsonMap settings = const {},
    Map<String, String?> secrets = const {},
    bool canWait = false,
  });

  Future<void> setEnabled(String channel, {required bool enabled});

  /// Links an account of the messenger to this phone, for a channel that is
  /// connected that way. Ends with a [ChannelLinked], after which the channel is
  /// set up with [settings] and connects, or with a [RuntimeRefusal].
  ///
  /// Whoever stops listening gives up, and everything is as before. A new
  /// attempt takes the place of the one before it.
  Stream<ChannelLinkStep> link(
    String channel,
    LinkRequest request, {
    JsonMap settings = const {},
  });

  List<SenderRequest> get requests;

  /// Answers a [SenderRequest]. With [isOwner] the person becomes an owner of the
  /// agent on that messenger, which only the user of the phone can say in the
  /// app. False says that it is somebody else, and null nothing.
  Future<void> decide(String requestId, {required bool allow, bool? isOwner});
}
