import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../local/this_phone.dart' show PhoneSettings;
import '../../words/words.dart';
import '../settings/choice_sheet.dart';

/// How hard the phone tries to be reached while its screen is off, by the
/// setting `energy.reliability`.
abstract final class Reliability {
  static const String path = 'energy.reliability';

  static String of(PhoneSettings settings) => '${settings[path] ?? 'auto'}';

  /// Whether one of the [messengersOnSockets] answers at once while the phone
  /// runs on its battery.
  static bool staysAwake(String chosen, AppFacts facts) => switch (chosen) {
    'maximum' => true,
    'saving' => false,
    _ => facts.isFullEdition,
  };

  static List<Choice<String>> choices(Words words, AppFacts facts) => [
    (
      value: 'auto',
      title: words.settingsSystemDefault,
      subtitle: facts.isFullEdition
          ? words.settingsSetReliabilityAutoFull
          : words.settingsSetReliabilityAuto,
    ),
    (
      value: 'maximum',
      title: words.settingsSetReliabilityMaximum,
      subtitle: words.settingsSetReliabilityMaximumMore,
    ),
    (
      value: 'saving',
      title: words.settingsSetReliabilitySaving,
      subtitle: words.settingsSetReliabilitySavingMore,
    ),
  ];

  /// Lets the user choose. Null when they did not choose another one.
  static Future<String?> choose(
    BuildContext context,
    WidgetRef ref, {
    required String chosen,
  }) async {
    final next = await showChoiceSheet(
      context,
      title: context.words.settingsSetReliability,
      choices: choices(context.words, ref.read(factsProvider)),
      chosen: chosen,
    );
    return next == null || next.value == chosen ? null : next.value;
  }
}
