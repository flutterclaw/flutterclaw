import '../model/request.dart';

/// Picks the level of [supported] that is nearest to [wanted].
///
/// Verbatim if supported, else the next weaker one, else the weakest there is.
/// Going down first means a request never costs more than what was asked for,
/// unless the model has nothing cheaper. Null when the model has no levels.
ReasoningEffort? nearestEffort(
  ReasoningEffort wanted,
  Iterable<ReasoningEffort> supported,
) {
  ReasoningEffort? below;
  ReasoningEffort? lowest;
  for (final level in supported) {
    if (lowest == null || level.index < lowest.index) lowest = level;
    if (level.index <= wanted.index &&
        (below == null || level.index > below.index)) {
      below = level;
    }
  }
  // "Off" is not a weaker form of thinking a little.
  if (below == ReasoningEffort.none && wanted != ReasoningEffort.none) {
    final levels = [
      for (final level in supported)
        if (level != ReasoningEffort.none) level,
    ]..sort((a, b) => a.index - b.index);
    return levels.firstOrNull ?? ReasoningEffort.none;
  }
  return below ?? lowest;
}
