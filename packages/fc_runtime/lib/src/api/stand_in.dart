import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:meta/meta.dart';

import 'model_trouble.dart';
import 'session.dart';

/// Says that another model answered than the one that was chosen, and why.
@immutable
final class StandIn {
  const StandIn({
    required this.model,
    required this.name,
    required this.chosen,
    required this.chosenName,
    required this.failure,
    this.isNews = true,
  });

  /// Null when nothing stood in for the model of [message].
  static StandIn? of(MessageRecord message) {
    final json = message.displayData.object(key);
    if (json == null) return null;
    final model = ModelRef.tryParse(json.str('model') ?? '');
    final chosen = ModelRef.tryParse(json.str('chosen') ?? '');
    if (model == null || chosen == null) return null;
    return StandIn(
      model: model,
      name: json.str('name') ?? model.model,
      chosen: chosen,
      chosenName: json.str('chosen_name') ?? chosen.model,
      failure:
          LlmFailure.values.asNameMap()[json.str('failure')] ??
          LlmFailure.unknown,
      isNews: json.flag('is_news'),
    );
  }

  /// Where it is in the display data of the answer.
  static const String key = 'stand_in';

  /// The model that answered, and what people call it.
  final ModelRef model;
  final String name;

  /// The one the user chose, which did not.
  final ModelRef chosen;
  final String chosenName;
  final LlmFailure failure;

  /// Whether the user has not read it below an earlier answer.
  final bool isNews;

  JsonMap toJson() => {
    'model': '$model',
    'name': name,
    'chosen': '$chosen',
    'chosen_name': chosenName,
    'failure': failure.name,
    'is_news': isNews,
  };

  StandIn known() => StandIn(
    model: model,
    name: name,
    chosen: chosen,
    chosenName: chosenName,
    failure: failure,
    isNews: false,
  );

  bool isLike(StandIn other) =>
      model == other.model &&
      chosen == other.chosen &&
      needsUser(failure) == needsUser(other.failure);

  /// One line for the chat.
  String describe(Phrases say) => switch (failure) {
    LlmFailure.unknown ||
    LlmFailure.formatError ||
    LlmFailure.replayInvalid ||
    LlmFailure.reasoningMandatory ||
    LlmFailure.toolsUnsupported ||
    LlmFailure.cancelled => say('{model} answered, because {chosen} did not.', {
      'model': name,
      'chosen': chosenName,
    }),
    _ => say('{model} answered, because {chosen} did not. {reason}', {
      'model': name,
      'chosen': chosenName,
      'reason': modelTrouble(LlmException(failure, ''), say),
    }),
  };
}
