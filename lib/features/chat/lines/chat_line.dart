import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;

import '../../../app/services/lending_desk.dart';

/// One thing between the title and the message field, from the point of view of
/// the reader. Two lines that say the same are equal, so that only what differs is
/// built again.
@immutable
sealed class ChatLine {
  const ChatLine(this.id);

  /// Stays the same as long as the line is about the same.
  final String id;

  /// What it shows.
  List<Object?> get _facts;

  /// Whether a reader who is further up should hear of it.
  bool get isNews => false;

  @override
  bool operator ==(Object other) =>
      other is ChatLine &&
      other.runtimeType == runtimeType &&
      other.id == id &&
      listEquals(other._facts, _facts);

  @override
  int get hashCode => Object.hash(runtimeType, id);
}

/// The time, where a pause was long.
final class TimeLine extends ChatLine {
  const TimeLine(super.id, this.at);

  final DateTime at;

  @override
  List<Object?> get _facts => [at];
}

/// What the user, or somebody else in a messenger, has written.
final class SaidLine extends ChatLine {
  const SaidLine(super.id, this.message, {this.showsAuthor = false});

  final UserMessage message;

  /// Whether the author has to be named, because the message above is from
  /// somebody else.
  final bool showsAuthor;

  @override
  List<Object?> get _facts => [message, showsAuthor];
}

/// What the user says at the moment, before it is a message.
final class HearingLine extends ChatLine {
  const HearingLine(super.id, this.text);

  final String text;

  @override
  List<Object?> get _facts => [text];
}

final class ReplyLine extends ChatLine {
  const ReplyLine(super.id, this.reply, {this.isLast = false});

  final AgentReply reply;

  /// Nothing came after it, the agent rests, and the user may write here.
  final bool isLast;

  @override
  bool get isNews => true;

  @override
  List<Object?> get _facts => [reply, isLast];
}

/// The agent has begun, and nothing it does has arrived yet.
final class StartLine extends ChatLine {
  const StartLine(super.id, this.since);

  final DateTime? since;

  @override
  List<Object?> get _facts => [since];
}

final class WorkLine extends ChatLine {
  const WorkLine(super.id, this.work);

  final Work work;

  @override
  List<Object?> get _facts => [work];
}

/// Pictures and files that were made on the way. They stay outside of the fold.
final class MadeLine extends ChatLine {
  const MadeLine(super.id, this.files);

  final List<ChatFile> files;

  @override
  bool get isNews => true;

  @override
  List<Object?> get _facts => files;
}

final class TodoLine extends ChatLine {
  const TodoLine(super.id, this.list, {required this.isAtWork});

  final TodoList list;
  final bool isAtWork;

  @override
  List<Object?> get _facts => [list, isAtWork];
}

/// A request or a question of the agent.
final class AskLine extends ChatLine {
  const AskLine(super.id, this.item, {this.index = 1, this.count = 1});

  final AskItem item;

  /// Of those that wait in this chat, from 1.
  final int index;
  final int count;

  @override
  bool get isNews => item.state is AskOpen;

  @override
  List<Object?> get _facts => [item, index, count];
}

/// The agent wants something of this phone.
final class LendLine extends ChatLine {
  const LendLine(super.id, this.lending, {this.index = 1, this.count = 1});

  final OpenLending lending;
  final int index;
  final int count;

  @override
  bool get isNews => true;

  @override
  List<Object?> get _facts => [lending, index, count];
}

final class FailureLine extends ChatLine {
  const FailureLine(super.id, this.failure, {required this.isLast});

  final ChatFailure failure;

  /// Only then there is something left to repair.
  final bool isLast;

  @override
  bool get isNews => true;

  @override
  List<Object?> get _facts => [failure, isLast];
}

final class NoticeLine extends ChatLine {
  const NoticeLine(super.id, this.notice);

  final ChatNotice notice;

  @override
  List<Object?> get _facts => [notice];
}

/// What was asked beside the conversation.
final class SideLine extends ChatLine {
  const SideLine(super.id, this.side);

  final SideItem side;

  @override
  bool get isNews => side.state is! SideWaiting;

  @override
  List<Object?> get _facts => [side];
}

/// What the user could say next, in the words of the machine.
final class NextLine extends ChatLine {
  const NextLine(super.id, this.texts);

  final List<String> texts;

  @override
  List<Object?> get _facts => texts;
}

/// Older messages did not arrive.
final class OlderFailedLine extends ChatLine {
  const OlderFailedLine() : super('older-failed');

  @override
  List<Object?> get _facts => const [];
}
