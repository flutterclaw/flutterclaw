import 'package:meta/meta.dart';

import 'agents.dart';
import 'asks.dart';
import 'chat.dart';
import 'chat_handle.dart';
import 'live.dart';
import 'models.dart';
import 'routines.dart';
import 'skills.dart';
import 'trouble.dart';

enum MachineKind {
  /// The agent inside this app.
  phone,
  hermes,
  openClaw,
}

/// Things some machines can do and others cannot. The app hides what is
/// missing instead of showing it disabled.
enum Ability {
  /// Speaking to the agent while it works.
  steer,

  /// A message that waits for the end of the current turn, on the machine.
  queue,

  /// Going back to an earlier message and answering it differently.
  edit,

  /// Continuing from an earlier message in a new chat.
  branch,
  renameChat,
  pinChat,
  archiveChat,
  deleteChat,
  markUnread,

  /// Full-text search over all chats.
  search,

  /// Pictures and files in messages.
  attachments,

  /// A model for one chat.
  chooseModel,

  /// How hard the model thinks, for one chat.
  chooseEffort,
  compact,
  export,
  commands,
  routines,
  editRoutines,
  skills,
  toggleSkills,
}

/// What a machine says about itself. Kept from the last time while there is no
/// connection, so that the screen does not flicker.
@immutable
final class MachineInfo {
  const MachineInfo({
    required this.name,
    this.version,
    this.abilities = const {},
    this.maxUploadBytes,
    this.warning,
  });

  /// Chosen by the user, or the name of the computer.
  final String name;

  /// As the machine reports it.
  final String? version;
  final Set<Ability> abilities;

  /// Null when unknown.
  final int? maxUploadBytes;

  /// Something the user should see to although the machine can be used, such as
  /// that it has not yet approved what this phone lends to it.
  final Trouble? warning;

  bool can(Ability ability) => abilities.contains(ability);

  @override
  bool operator ==(Object other) =>
      other is MachineInfo &&
      other.name == name &&
      other.version == version &&
      other.maxUploadBytes == maxUploadBytes &&
      other.warning == warning &&
      other.abilities.length == abilities.length &&
      other.abilities.containsAll(abilities);

  @override
  int get hashCode => Object.hash(
    name,
    version,
    maxUploadBytes,
    warning,
    Object.hashAllUnordered(abilities),
  );
}

/// What the connection to a machine is doing.
@immutable
sealed class MachineLink {
  const MachineLink();

  bool get isUp => this is LinkUp;
}

/// Not connected on purpose, such as in the background with nothing to do.
final class LinkResting extends MachineLink {
  const LinkResting();
}

final class LinkConnecting extends MachineLink {
  const LinkConnecting({this.last});

  /// Why the previous attempt failed.
  final Trouble? last;
}

final class LinkUp extends MachineLink {
  const LinkUp();
}

/// Tries again by itself at [retryAt].
final class LinkWaiting extends MachineLink {
  const LinkWaiting({required this.trouble, required this.retryAt});

  final Trouble trouble;
  final DateTime retryAt;
}

/// This phone has no network. Nothing is tried until it has one.
final class LinkNoNetwork extends MachineLink {
  const LinkNoNetwork();
}

/// Trying again would not help: the user has to do something first.
final class LinkBlocked extends MachineLink {
  const LinkBlocked(this.trouble);

  final Trouble trouble;
}

/// A place where agents live: this phone, or a Hermes or OpenClaw server.
///
/// Objects of this kind live as long as the machine is known to the app. They
/// connect when somebody needs them and rest otherwise.
abstract interface class Machine {
  /// Never changes and is unique among the machines of this app.
  String get id;

  MachineKind get kind;

  Live<MachineInfo> get info;

  Live<MachineLink> get link;

  /// Tries to connect at once, because the user asked for it.
  void retry();

  AgentBook get agents;

  ModelBook get models;

  /// Null when the machine has no [Ability.routines].
  RoutineBook? get routines;

  /// Null when the machine has no [Ability.skills].
  SkillBook? get skills;

  /// Questions and requests of all agents that wait for the user, oldest first.
  Live<List<Ask>> get asks;

  /// Answers an [ApprovalAsk], whether its chat is open or not.
  ///
  /// It fails instead of waiting when there is no connection: a late "allow"
  /// is dangerous.
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice);

  /// Answers a [QuestionAsk] with one or more values per question. Null means
  /// that the user would rather write something else.
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  );

  /// A list of chats that stays up to date until it is closed.
  ChatFeed chats(ChatFilter filter);

  /// The chat with the id [chatId]. Handles of one chat share their state; each
  /// has to be closed.
  ChatHandle openChat(String agentId, String chatId);

  /// A chat that does not exist yet. The machine hears of it with the first
  /// message.
  ChatHandle newChat(String agentId);

  Future<void> rename(ChatRef chat, String title);

  Future<void> setPinned(ChatRef chat, {required bool pinned});

  Future<void> setArchived(ChatRef chat, {required bool archived});

  Future<void> setUnread(ChatRef chat, {required bool unread});

  Future<void> delete(ChatRef chat);

  /// The chat as a text file.
  Future<ChatExport> export(ChatRef chat);
}
