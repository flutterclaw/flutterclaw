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
    this.isGroup = false,
    this.preview = '',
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
  final bool isGroup;

  /// Start of what they wrote. Untrusted.
  final String preview;
  final DateTime createdAt;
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

  /// Settings of a channel, without secrets.
  JsonMap settingsOf(String channel);

  /// Checks settings and secrets with the service, stores them and reconnects.
  /// What is not mentioned stays as it is, and so does a secret with an empty
  /// text. Null removes a setting or a secret.
  Future<ChannelView> configure(
    String channel, {
    JsonMap settings = const {},
    Map<String, String?> secrets = const {},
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

  /// Answers a [SenderRequest].
  Future<void> decide(String requestId, {required bool allow});
}
