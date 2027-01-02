import '../model/model_info.dart';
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

/// What to ask of [model] when nobody has chosen a level: medium, or high for
/// a model without it. Null when the model is known to think no more than that
/// by itself, or when that is not known: a level of ours only ever makes an
/// answer faster and cheaper.
ReasoningEffort? gentlerEffort(ModelInfo model) {
  final own = model.defaultEffort;
  if (own == null) return null;
  for (final level in const [ReasoningEffort.medium, ReasoningEffort.high]) {
    if (level.index < own.index && model.efforts.contains(level)) return level;
  }
  return null;
}

/// The level that is asked of [model] for [chosen], which is null when nobody
/// has chosen one. Null when nothing is said about it.
ReasoningEffort? askedOf(ModelInfo model, ReasoningEffort? chosen) =>
    chosen == null
    ? gentlerEffort(model)
    : nearestEffort(chosen, model.efforts);
