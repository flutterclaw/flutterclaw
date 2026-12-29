import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// Changes one thing about the agent of the page.
typedef ChangeAgent = void Function(
  Object key,
  AgentProfile Function(AgentProfile agent) edit,
);

/// How varied and how long the answers of an agent are. Both are left to the
/// model unless the user chooses.
class AnswerSettings extends StatelessWidget {
  const AnswerSettings({
    required this.profile,
    required this.onChange,
    super.key,
  });

  final AgentProfile profile;
  final ChangeAgent onChange;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final variety = profile.temperature;
    final length = profile.maxOutputTokens;
    final varieties = <double?, (String, String?)>{
      null: (words.agentsVarietyModel, null),
      0.2: (words.agentsVarietySteady, words.agentsVarietySteadyMore),
      0.7: (words.agentsVarietyBalanced, null),
      1.0: (words.agentsVarietyWide, words.agentsVarietyWideMore),
    };
    final lengths = <int?, String>{
      null: words.agentsLengthModel,
      1000: words.agentsLengthShort,
      4000: words.agentsLengthMedium,
      16000: words.agentsLengthLong,
    };
    // A value from another version or another app is kept and shown.
    if (!varieties.containsKey(variety)) {
      varieties[variety] = (
        words.agentsVarietyOwn(words.number(variety!)),
        null,
      );
    }
    if (!lengths.containsKey(length)) {
      lengths[length] = words.agentsLengthOwn(length!);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          header: words.agentsVariety,
          footer: words.agentsVarietyMore,
          children: [
            for (final MapEntry(key: value, value: (title, subtitle))
                in varieties.entries)
              FcCheckRow.single(
                title: title,
                subtitle: subtitle,
                selected: value == variety,
                onTap: () => onChange(
                  'variety',
                  (agent) => agent.copyWith(temperature: value),
                ),
              ),
          ],
        ),
        FcSection(
          header: words.agentsLength,
          footer: words.agentsLengthMore,
          children: [
            for (final MapEntry(key: value, value: title) in lengths.entries)
              FcCheckRow.single(
                title: title,
                selected: value == length,
                onTap: () => onChange(
                  'length',
                  (agent) => agent.copyWith(maxOutputTokens: value),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
