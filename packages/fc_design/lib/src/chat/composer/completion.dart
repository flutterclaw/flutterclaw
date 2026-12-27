import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../foundation/icons.dart';

enum FcCompletionKind {
  /// `/` at the beginning of the text.
  command,

  /// `@` at the beginning of a word.
  mention,
}

/// The word that the user is writing.
@immutable
final class FcCompletionQuery {
  const FcCompletionQuery(this.kind, this.text, this.range);

  /// Null if the caret is not in a command or a mention.
  static FcCompletionQuery? at(TextEditingValue value) {
    final caret = value.selection;
    if (!caret.isValid || !caret.isCollapsed) return null;
    final before = value.text.substring(0, caret.baseOffset);
    final match = _command.firstMatch(before) ?? _mention.firstMatch(before);
    if (match == null) return null;
    final sign = match[1]!;
    final start = before.length - match[2]!.length - 1;
    return FcCompletionQuery(
      sign == '/' ? FcCompletionKind.command : FcCompletionKind.mention,
      match[2]!,
      TextRange(start: start, end: before.length),
    );
  }

  static final _command = RegExp(r'^(/)(\S*)$');

  // Not in the middle of a word, which would be an address.
  static final _mention = RegExp(r'(?:^|[\s(])(@)([^\s@]*)$');

  final FcCompletionKind kind;

  /// Without the sign.
  final String text;

  /// Where it stands, with the sign.
  final TextRange range;
}

/// A command, a skill, a file or an agent that the user can mean.
@immutable
final class FcCompletion {
  const FcCompletion({
    required this.label,
    required this.insert,
    this.detail,
    this.icon,
    this.section,
    this.sends = false,
  });

  /// "/model", "report.pdf".
  final String label;

  /// Takes the place of what has been written, followed by a space.
  final String insert;

  /// One line about it.
  final String? detail;
  final FcIcon? icon;

  /// Title above the first of a group: "Commands", "Skills".
  final String? section;

  /// A command without arguments is sent at once.
  final bool sends;
}

/// Finds what fits a query, the best first. The answer to an older query is
/// ignored.
typedef FcComplete = FutureOr<List<FcCompletion>> Function(
  FcCompletionQuery query,
);
