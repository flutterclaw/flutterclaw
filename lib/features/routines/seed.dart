import 'dart:math' show min;

import 'package:fc_client/fc_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a new routine starts with, when the user picked an example.
final class RoutineSeed {
  const RoutineSeed({
    required this.name,
    required this.prompt,
    required this.timing,
    this.needs = const {},
    this.incomplete,
  });

  final String name;
  final String prompt;
  final RoutineTiming timing;

  /// The tools without which [prompt] cannot be done, and which a routine may use
  /// only when the user has turned them on.
  final Set<String> needs;

  /// What is said when [prompt] is used as it is, although the user has to write
  /// its end. Null for one that is complete.
  final String? incomplete;

  bool get isForPhone => timing is RunOnEvent;

  /// Whether [text] is still [prompt] with some changes, and not another task
  /// written over it: a third of the beginning and the end has stayed.
  bool isIn(String text) {
    final most = min(text.length, prompt.length);
    var start = 0;
    while (start < most && text[start] == prompt[start]) {
      start++;
    }
    var end = 0;
    while (end < most - start &&
        text[text.length - 1 - end] == prompt[prompt.length - 1 - end]) {
      end++;
    }
    return (start + end) * 3 >= prompt.length;
  }
}

/// Hands a seed to the editor that opens next, once.
final class SeedBox {
  RoutineSeed? _seed;

  void leave(RoutineSeed seed) => _seed = seed;

  RoutineSeed? take() {
    final seed = _seed;
    _seed = null;
    return seed;
  }
}

final routineSeedProvider = Provider<SeedBox>((ref) => SeedBox());
