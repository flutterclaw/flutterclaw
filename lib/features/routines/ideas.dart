import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart' show FcIcon;
import 'package:fc_runtime/fc_runtime.dart' show CronTrigger;

import '../../words/words.dart';
import 'seed.dart';

typedef RoutineIdea = ({FcIcon icon, RoutineSeed seed});

extension RoutineIdeas on Words {
  /// What an agent can do by itself, the most useful first. Only this phone can
  /// wait for something, see [RoutineSeed.isForPhone].
  List<RoutineIdea> routineIdeas({required bool isPhone}) => [
    (
      icon: FcIcon.calendar,
      seed: RoutineSeed(
        name: routinesExampleBriefing,
        prompt: routinesExampleBriefingPrompt,
        timing: const RunByCron('30 7 * * 1-5'),
        needs: const {'calendar', 'reminders', 'location'},
      ),
    ),
    (
      icon: FcIcon.alarm,
      seed: RoutineSeed(
        name: routinesExampleTomorrow,
        prompt: routinesExampleTomorrowPrompt,
        timing: const RunByCron('0 20 * * *'),
        needs: const {'calendar', 'reminders', 'location'},
      ),
    ),
    (
      icon: FcIcon.document,
      seed: RoutineSeed(
        name: routinesExampleNews,
        prompt: routinesExampleNewsPrompt,
        timing: const RunByCron('0 18 * * *'),
        incomplete: routinesExampleNewsTopic,
      ),
    ),
    (
      icon: FcIcon.mail,
      seed: RoutineSeed(
        name: routinesExampleMail,
        prompt: routinesExampleMailPrompt,
        timing: const RunOnEvent(MailComes(every: CronTrigger.defaultPace)),
        needs: const {'email'},
      ),
    ),
    (
      icon: FcIcon.web,
      seed: RoutineSeed(
        name: routinesExamplePage,
        prompt: routinesExamplePagePrompt,
        // The user has to say which page.
        timing: const RunOnEvent(
          PageChanges('', every: CronTrigger.defaultPace),
        ),
      ),
    ),
    (
      icon: FcIcon.history,
      seed: RoutineSeed(
        name: routinesExampleReview,
        prompt: routinesExampleReviewPrompt,
        timing: const RunByCron('0 17 * * 5'),
        needs: const {'calendar', 'reminders'},
      ),
    ),
    (
      icon: FcIcon.payment,
      seed: RoutineSeed(
        name: routinesExampleBills,
        prompt: routinesExampleBillsPrompt,
        timing: const RunByCron('0 9 1 * *'),
        needs: const {'calendar', 'reminders', 'email'},
      ),
    ),
  ].where((idea) => isPhone || !idea.seed.isForPhone).toList();
}
