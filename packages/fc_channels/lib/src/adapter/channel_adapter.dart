import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

import 'channel_event.dart';
import 'service_client.dart';

// Whoever throws a [ChannelProblem] names one.
export 'package:fc_runtime/fc_runtime.dart' show ChannelFault;

/// Why a channel does not work.
///
/// [message] is shown to the owner: an English sentence without secrets that
/// says what is wrong and, if [needsOwner], what to do about it.
final class ChannelProblem implements Exception {
  /// It may work the next time: no network, the service is down or asks to
  /// wait.
  const ChannelProblem.passing(
    this.message, {
    this.fault = ChannelFault.other,
    this.retryAfter,
  }) : needsOwner = false,
       details = const [];

  /// Trying again is useless until the owner does something: the token was
  /// revoked, a permission is missing, another program uses the same bot.
  const ChannelProblem.needsOwner(
    this.message, {
    required this.fault,
    this.details = const [],
  }) : needsOwner = true,
       retryAfter = null;

  final String message;

  /// The same as [message], for programs.
  final ChannelFault fault;

  /// What [fault] is about, such as the names of missing rights.
  final List<String> details;
  final bool needsOwner;

  /// How long the service asked to wait.
  final Duration? retryAfter;

  @override
  String toString() => 'ChannelProblem: $message';
}

/// The bot or number a channel uses.
@immutable
final class ChannelAccount {
  const ChannelAccount({required this.id, required this.name});

  final String id;

  /// Such as `@my_bot` or `+34 600 000 000`.
  final String name;
}

/// How an answer can be shown while it is being written.
enum PreviewSupport {
  none,

  /// A draft that disappears by itself. The answer is then sent as a new
  /// message.
  draft,

  /// A message that is edited until it holds the answer.
  message,
}

/// What a channel can do.
@immutable
final class ChannelTraits {
  const ChannelTraits({
    this.directPreview = PreviewSupport.none,
    this.groupPreview = PreviewSupport.none,
    this.previewInterval = const Duration(seconds: 1),
    this.typingInterval,
    this.hasButtons = false,
    this.canSync = false,
    this.needsOpus = false,
    this.changes = const {},
    this.listsGroups = false,
    this.canStartWithCode = false,
    this.threadsAreTalks = false,
    this.answersInThreads = false,
    this.canQuote = true,
  });

  final PreviewSupport directPreview;
  final PreviewSupport groupPreview;

  /// Shortest time between two updates of a preview.
  final Duration previewInterval;

  /// How often "typing…" has to be repeated to stay visible. Null when the
  /// channel has no such sign.
  final Duration? typingInterval;
  final bool hasButtons;

  /// Whether [ChannelAdapter.sync] works.
  final bool canSync;

  /// Whether a recording is a voice message there only as Ogg Opus, and an
  /// ordinary sound file as anything else.
  final bool needsOpus;

  /// What can be done with a message that is in a chat already. An adapter that
  /// can do something of it is a [ChannelChanges].
  final Set<MessageAct> changes;

  /// Whether an adapter is a [ListsGroups].
  final bool listsGroups;

  /// Whether a link to the chat can hold a code, which the messenger sends as
  /// `/start <code>` when somebody begins to write there with that link.
  final bool canStartWithCode;

  /// Whether a thread is a short talk about one thing. Then the agent goes on
  /// there with whom it answered last, without being mentioned again. A topic of
  /// Telegram is a whole room instead.
  final bool threadsAreTalks;

  /// Whether what is addressed to the agent in a channel is answered in a thread
  /// below it: an answer there cannot quote, and nobody would see whom it is for.
  final bool answersInThreads;

  /// Whether people can answer one message, and the channel says which.
  final bool canQuote;
}

/// Something the owner fills in to connect a channel.
@immutable
final class ChannelField {
  const ChannelField({
    required this.key,
    required this.label,
    this.help = '',
    this.isSecret = false,
    this.isRequired = true,
    this.example,
  }) : isSwitch = false,
       isOnAtFirst = false;

  /// Something to turn on or off.
  const ChannelField.toggle({
    required this.key,
    required this.label,
    this.help = '',
    this.isOnAtFirst = false,
  }) : isSwitch = true,
       isSecret = false,
       isRequired = false,
       example = null;

  /// Key in the settings of the channel, or name of the secret.
  final String key;
  final String label;

  /// Where to find it.
  final String help;

  /// Secrets go to the keychain, the rest to the configuration.
  final bool isSecret;
  final bool isRequired;
  final String? example;

  /// Whether the value is true or false. Read it with [ChannelSetup.isOn].
  final bool isSwitch;

  /// Whether a switch is on without a value.
  final bool isOnAtFirst;
}

/// What the owner has decided about somebody before they write.
enum Standing {
  /// They get answers.
  letIn,

  /// They get one answer, and the owner is asked.
  asked,

  /// Nothing of them is wanted, not even that they wrote.
  ignored,
}

/// Everything an adapter works with.
final class ChannelSetup {
  ChannelSetup({
    required this.settings,
    required this.secrets,
    required this.http,
    this.clock = const SystemClock(),
    this.phrases = inEnglish,
    this.agentName = _nobody,
    this.standingOf = _nothingWanted,
    Random? random,
  }) : random = random ?? Random();

  /// The `channels.<id>` section of the configuration.
  final JsonMap settings;

  /// By [ChannelField.key].
  final Map<String, String> secrets;
  final ServiceClient http;
  final Clock clock;

  /// For what the owner reads, such as why a message was not sent.
  final PhrasesNow phrases;

  /// The agent that answers in direct chats now, for a messenger in which it
  /// writes with the name of somebody else.
  final String Function() agentName;

  /// How somebody stands in a chat now, or the chat as a whole without them. For
  /// the account with which the owner writes to people: whatever arrives there of
  /// somebody who is [Standing.ignored] ends in the adapter, without a trace.
  final Standing Function(ChatRef chat, SenderRef? sender) standingOf;
  final Random random;

  static String _nobody() => '';

  static Standing _nothingWanted(ChatRef chat, SenderRef? sender) =>
      Standing.ignored;

  /// Whether the switch [key] is on, also when a form or a file wrote it as a
  /// word. Without a value it is [atFirst].
  bool isOn(String key, {bool atFirst = false}) =>
      settings.boolean(key) ??
      (settings[key] == null
          ? atFirst
          : const {'yes', 'true', 'on'}.contains(field(key).toLowerCase()));

  /// A setting or secret as text; empty when it is missing.
  String field(String key) => (secrets[key] ?? settings.str(key) ?? '').trim();
}

/// A kind of channel, such as Telegram.
abstract interface class ChannelKind {
  /// Lowercase and permanent: `telegram`.
  String get id;
  String get name;
  ChannelTraits get traits;
  List<ChannelField> get fields;

  /// Asks the service whether the settings are right, without connecting.
  /// Throws a [ChannelProblem] when they are not.
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel);

  ChannelAdapter open(ChannelSetup setup);
}

/// What an adapter can ask of the core while it runs.
abstract interface class ChannelLink {
  /// The connection works. The waiting time after the next failure starts over
  /// once it has worked for a while.
  void connected(ChannelAccount account);

  /// Tells the owner about something that keeps part of the channel from working
  /// while the connection goes on, such as a right that is missing. Null once it
  /// is repaired; whoever reports a problem has to notice that. A new
  /// connection does not take it back.
  void limited(ChannelProblem? problem);

  /// Hands over an event. When this completes, the event is either on disk or
  /// certainly not wanted, and only then may it be acknowledged to the service,
  /// or forgotten by an adapter that keeps it with [remember] meanwhile. It does
  /// not wait for the agent.
  ///
  /// Hand events over in their order, without waiting for the one before: parts
  /// that belong together are stored together. An error means that the event was
  /// not stored: do not acknowledge it, and end [ChannelAdapter.run] with it.
  Future<void> receive(ChannelEvent event);

  /// Small values that survive a restart, such as the last update seen. Null
  /// deletes one. On disk when [remember] returns.
  String? recall(String key);
  void remember(String key, String? value);

  /// Commands to offer in the menu of the channel.
  List<CommandInfo> get commands;

  /// Every command that somebody can use here, also those of the owner. To tell
  /// a command from a message and for nothing that people see; who may run it is
  /// decided later.
  List<CommandInfo> get allCommands;
}

@immutable
final class ChannelButton {
  const ChannelButton({
    required this.label,
    required this.value,
    this.style = ButtonStyle.plain,
  });

  final String label;

  /// Comes back in `ButtonPressed.value`. At most 60 ASCII characters.
  final String value;
  final ButtonStyle style;
}

enum ButtonStyle { plain, positive, destructive }

/// An adapter that can find out whether its connection is still alive.
///
/// While the phone sleeps no timer advances: a heartbeat is not sent, and a
/// timeout does not run out. The system wakes the phone from time to time, and
/// then the core asks.
abstract interface class ChecksConnection {
  /// Does now what should have happened while the phone was asleep, by
  /// [Clock.elapsed], and ends [ChannelAdapter.run] or renews the request when
  /// the connection turns out to be dead. Does nothing without a connection.
  ///
  /// Completes when it is known how things stand, and never with an error. The
  /// phone stays awake until then, for some seconds at most.
  Future<void> checkConnection();
}

/// The connection to one account of a service.
///
/// An adapter translates and nothing else. It does not decide who may write to
/// the agent, does not keep messages, and does not try again by itself: the core
/// does that the same way for every channel. All its methods may be called at the
/// same time, and the sending ones also work while [run] is not running.
abstract interface class ChannelAdapter {
  /// Connects, then receives until the connection is lost or [cancel] fires.
  ///
  /// Completes when [cancel] fired and nothing is left behind: no socket, no
  /// request, no timer. Otherwise ends with a [ChannelProblem]. Calling it again
  /// connects anew and continues where it left off, if the service allows it.
  Future<void> run(ChannelLink link, CancelToken cancel);

  /// Fetches what is waiting and returns without keeping a connection, for the
  /// few seconds the system grants an app in the background. Only when
  /// [ChannelTraits.canSync].
  Future<void> sync(ChannelLink link, CancelToken cancel);

  /// Sends [message], converted from Markdown and split as the service needs.
  ///
  /// Does not throw. When some parts of a long text went out and a later one
  /// failed, the outcome is [SendUncertain]: sending all of it again would
  /// repeat the first parts. [preview] is a message made by [showPreview], which
  /// becomes the first part.
  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  });

  /// Shows [text], the answer so far, and returns what identifies the preview.
  /// [current] is the result of the previous call. Throws a [ChannelProblem]
  /// when it does not work, and the core then goes on without a preview.
  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  });

  /// Removes a preview that will not become an answer.
  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  });

  /// Shows "typing…" for a moment.
  Future<void> showTyping(DeliveryTarget target, {required CancelToken cancel});

  /// Asks something with buttons below and returns the id of the message. Only
  /// when [ChannelTraits.hasButtons].
  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  });

  /// Replaces a question by its outcome, without buttons.
  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  });
}

/// A messenger in which something can happen to a message after it was sent.
abstract interface class ChannelChanges {
  /// Does the `change` of [message], which is one of [ChannelTraits.changes].
  ///
  /// Like `send` it does not throw and does not try again by itself. A message
  /// that is gone already counts as deleted.
  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  });
}

/// A kind of channel in which people are known by something that the owner can
/// write in several ways, such as a phone number.
abstract interface class NamesChats {
  /// The id of the chat that [text] means and what to call it, or null when it is
  /// something else, such as a name.
  ({String id, String name})? chatMeant(String text);
}

/// A messenger that says in which groups the account is. Its kind has
/// [ChannelTraits.listsGroups].
abstract interface class ListsGroups {
  /// Throws a [ChannelProblem] when they cannot be found out now.
  Future<List<ChannelGroup>> groups({required CancelToken cancel});
}

/// A messenger that can say what is behind the id of a chat before anything has
/// come from there.
abstract interface class KnowsChats {
  /// Whether [chatId] is a chat with one person, which this account still has.
  /// Throws a [ChannelProblem] when it cannot be found out now.
  Future<bool> isPrivate(String chatId, {required CancelToken cancel});
}

/// A messenger whose messages can be marked with a reaction. An adapter that
/// can do it implements this as well.
abstract interface class ChannelReactions {
  /// Marks a message of the other side as seen: the agent has it. Nothing
  /// depends on the mark, so it is not tried again and no problem is thrown
  /// for it.
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  });
}
