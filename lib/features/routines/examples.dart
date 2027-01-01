import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'ideas.dart';
import 'schedule_words.dart';
import 'seed.dart';

/// Some routines to begin with, which fill in the editor.
class RoutineExamples extends ConsumerWidget {
  const RoutineExamples({
    required this.isPhone,
    required this.onChosen,
    super.key,
  });

  /// Whether the routine will be one of this phone.
  final bool isPhone;
  final ValueChanged<RoutineSeed> onChosen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final when = When.of(context);
    final hasMail = ref
        .watch(thisPhoneProvider)
        .mail
        .all
        .watch(context)
        .isNotEmpty;
    return FcSection(
      header: words.routinesExamples,
      children: [
        for (final (:icon, :seed) in words.routineIdeas(isPhone: isPhone))
          FcRow(
            icon: icon,
            iconTile: true,
            title: seed.name,
            subtitle: switch (seed.timing) {
              RunOnEvent(trigger: MailComes()) when !hasMail =>
                words.routinesExampleMailConnect,
              // Nobody has said yet which one.
              RunOnEvent(trigger: PageChanges()) => words.routinesKindPage,
              final timing => words.schedule(timing, when),
            },
            onTap: () => onChosen(seed),
          ),
      ],
    );
  }
}
