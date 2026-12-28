import 'package:fc_client/fc_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a new routine starts with, when the user picked an example.
final class RoutineSeed {
  const RoutineSeed({
    required this.name,
    required this.prompt,
    required this.timing,
    this.needs = const {},
  });

  final String name;
  final String prompt;
  final RoutineTiming timing;

  /// The tools without which [prompt] cannot be done, and which a routine may use
  /// only when the user has turned them on.
  final Set<String> needs;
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
