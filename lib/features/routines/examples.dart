import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import 'schedule_words.dart';
import 'seed.dart';

/// Some routines to begin with, which open the editor filled in.
class RoutineExamples extends StatelessWidget {
  const RoutineExamples({required this.onChosen, super.key});

  final ValueChanged<RoutineSeed> onChosen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final examples = [
      (
        FcIcon.calendar,
        RoutineSeed(
          name: words.routinesExampleBriefing,
          prompt: words.routinesExampleBriefingPrompt,
          timing: const RunByCron('30 7 * * 1-5'),
          needs: const {'calendar', 'reminders', 'location'},
        ),
      ),
      (
        FcIcon.history,
        RoutineSeed(
          name: words.routinesExampleReview,
          prompt: words.routinesExampleReviewPrompt,
          timing: const RunByCron('0 17 * * 5'),
          needs: const {'calendar', 'reminders'},
        ),
      ),
      (
        FcIcon.timer,
        RoutineSeed(
          name: words.routinesExamplePlants,
          prompt: words.routinesExamplePlantsPrompt,
          timing: const RunEvery(Duration(days: 3)),
        ),
      ),
      (
        FcIcon.show,
        RoutineSeed(
          name: words.routinesExampleLook,
          prompt: words.routinesExampleLookPrompt,
          timing: const RunEvery(Duration(minutes: 30)),
        ),
      ),
    ];
    return FcSection(
      header: words.routinesExamples,
      footer: words.routinesExampleLookCost,
      children: [
        for (final (icon, seed) in examples)
          FcRow(
            icon: icon,
            iconTile: true,
            title: seed.name,
            subtitle: words.schedule(seed.timing, when),
            onTap: () => onChosen(seed),
          ),
      ],
    );
  }
}
