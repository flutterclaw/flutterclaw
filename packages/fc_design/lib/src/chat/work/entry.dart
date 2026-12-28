import 'package:flutter/foundation.dart';

import '../../foundation/icons.dart';
import '../reply_stream.dart';

/// Something that happened between a message of the user and the answer.
@immutable
sealed class FcWorkEntry {
  const FcWorkEntry({required this.id});

  /// Unique in the conversation. What is open stays open under this name.
  final String id;
}

enum FcStepState {
  running,
  done,

  /// It failed for good. A step that was tried again with success is not failed,
  /// and neither is a search that found nothing.
  failed,

  /// It was not run: refused, or the agent was stopped before.
  skipped,
}

/// One thing the agent did, in the words of the user.
final class FcStep extends FcWorkEntry {
  const FcStep({
    required super.id,
    required this.label,
    this.target,
    this.icon = FcIcon.tool,
    this.state = FcStepState.done,
    this.duration,
    this.startedAt,
    this.place,
    this.result,
    this.details = const [],
    this.parallel = false,
    this.onOpen,
    this.onUnfold,
  });

  /// "Checked your calendar", or "Checking your calendar" while it runs. Never the
  /// name of a function.
  final String label;

  /// What it was about: a file, a person, an address.
  final String? target;

  final FcIcon icon;
  final FcStepState state;

  /// Of a step that has ended.
  final Duration? duration;

  /// Of a step that runs. Its time counts up.
  final DateTime? startedAt;

  /// The machine it ran on. Null if there is only one.
  final String? place;

  /// What came out, in one sentence.
  final String? result;

  /// Input and output, in the order in which they are shown.
  final List<FcDetail> details;

  /// It ran at the same time as the step before it.
  final bool parallel;

  /// Shows more about it on a page of its own, such as the chat of a helper. For
  /// a step without [details].
  final VoidCallback? onOpen;

  /// Somebody wants to see the [details], of which there may be more.
  final VoidCallback? onUnfold;
}

/// What the agent thought before it went on.
final class FcThinking extends FcWorkEntry {
  const FcThinking({
    required super.id,
    required String this.text,
    this.duration,
  }) : stream = null;

  /// Thinking that goes on.
  const FcThinking.live({required super.id, required FcReplyStream this.stream})
    : text = null,
      duration = null;

  /// Null while it goes on. The words are in [stream] then.
  final String? text;
  final FcReplyStream? stream;
  final Duration? duration;
}

/// Something the agent said on the way to its answer.
final class FcInterimText extends FcWorkEntry {
  const FcInterimText({required super.id, required this.text});

  /// Markdown.
  final String text;
}

enum _DetailKind { code, json, output, diff }

/// The raw input or output of a step, for people who want to see it.
@immutable
final class FcDetail {
  /// A command, a query, a text.
  const FcDetail.code(this.title, this.text, {this.language = ''})
    : _kind = _DetailKind.code;

  /// Shown with one value per line. Text that is no JSON is shown as it is.
  const FcDetail.json(this.title, this.text)
    : _kind = _DetailKind.json,
      language = 'json';

  /// What a program wrote, with the colors of a terminal.
  const FcDetail.output(this.title, this.text)
    : _kind = _DetailKind.output,
      language = '';

  /// A patch in the unified format.
  const FcDetail.diff(this.title, this.text)
    : _kind = _DetailKind.diff,
      language = 'diff';

  /// "Input", "Output", "Command", or the name of a file.
  final String title;
  final String text;
  final String language;
  final _DetailKind _kind;

  T when<T>({
    required T Function() code,
    required T Function() json,
    required T Function() output,
    required T Function() diff,
  }) => switch (_kind) {
    _DetailKind.code => code(),
    _DetailKind.json => json(),
    _DetailKind.output => output(),
    _DetailKind.diff => diff(),
  };
}
