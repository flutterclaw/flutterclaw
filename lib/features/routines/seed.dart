import 'package:fc_client/fc_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What a new routine starts with, when the user picked an example.
final class RoutineSeed {
  const RoutineSeed({
    required this.name,
    required this.prompt,
    required this.timing,
  });

  final String name;
  final String prompt;
  final RoutineTiming timing;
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
