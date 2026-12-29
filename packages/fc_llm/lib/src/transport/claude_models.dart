import 'dart:math';

import 'package:meta/meta.dart';

import '../model/request.dart';

/// How a Claude model is told how much to think.
enum ClaudeThinking {
  /// `{type: enabled, budget_tokens}`; no effort levels.
  budget,

  /// `{type: adaptive}` with an effort level.
  adaptive,
}

final RegExp _named = RegExp(
  r'claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:[-.](\d{1,2})(?!\d))?',
);
final RegExp _older = RegExp(r'claude-(?:instant|v?[123](?![0-9]))');

/// What the Messages API accepts for one Claude model, read from its id.
@immutable
final class ClaudeModel {
  const ClaudeModel._(this.family, this.major, this.minor);

  /// Null when [id] is not a Claude model. The id may carry the prefixes of
  /// Bedrock and of aggregators.
  static ClaudeModel? tryParse(String id) {
    final text = id.toLowerCase();
    if (!text.contains('claude')) return null;
    final match = _named.firstMatch(text);
    if (match != null) {
      return ClaudeModel._(
        match[1]!,
        int.parse(match[2]!),
        int.parse(match[3] ?? '0'),
      );
    }
    if (_older.hasMatch(text)) return const ClaudeModel._('claude', 3, 0);
    // An unknown name is more likely new than old.
    return const ClaudeModel._('claude', 99, 0);
  }

  final String family;
  final int major;
  final int minor;

  bool _atLeast(int major, int minor) =>
      this.major > major || this.major == major && this.minor >= minor;

  bool _is(int major, int minor) => this.major == major && this.minor == minor;

  ClaudeThinking get thinking =>
      family == 'haiku' && !_atLeast(5, 0) || !_atLeast(4, 6)
      ? ClaudeThinking.budget
      : ClaudeThinking.adaptive;

  /// Thinks unless told otherwise. The first adaptive models do not.
  bool get thinksByDefault => _atLeast(5, 0);

  /// The `thinking` value that switches reasoning off, or null when the model
  /// has none. The lowest effort is the nearest thing then.
  Map<String, Object?>? get thinkingOff => switch (family) {
    'opus' when !_atLeast(5, 1) => const {'type': 'disabled'},
    'sonnet' when _is(5, 5) => const {'type': 'between_tools'},
    'sonnet' when !_atLeast(5, 1) => const {'type': 'disabled'},
    'haiku' when !_atLeast(5, 6) => const {'type': 'disabled'},
    'claude' when major == 3 => const {'type': 'disabled'},
    _ => null,
  };

  /// Whether `temperature` is accepted at all.
  bool get takesTemperature => !_atLeast(4, 7);

  /// Tokens to think with, for [ClaudeThinking.budget].
  static int budgetFor(ReasoningEffort effort) => switch (effort) {
    ReasoningEffort.none => 0,
    ReasoningEffort.minimal => 1024,
    ReasoningEffort.low => 4000,
    ReasoningEffort.medium => 8000,
    ReasoningEffort.high => 16000,
    ReasoningEffort.xhigh || ReasoningEffort.max => 32000,
  };
}

/// Claude takes a temperature up to 1 and refuses more, while other models
/// behind the same format take up to 2.
double? claudeTemperature(double? wanted, ClaudeModel? claude) =>
    wanted == null || claude == null ? wanted : min(wanted, 1);
