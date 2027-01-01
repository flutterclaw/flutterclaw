import 'package:fc_phone/fc_phone.dart' show Phone, PhoneApp;

import '../../../local/this_phone.dart' show PhoneAgents;
import '../../../words/words.dart';
import 'choose_app.dart';
import 'may_tool.dart';

/// Makes [may] all that the routine [routineId] may do. What it may do in an app
/// is kept with the name of that app.
Future<void> keepAllowed(
  PhoneAgents agents,
  Phone phone,
  Words words,
  String routineId,
  Set<String> may,
) async {
  final named = may.any((name) => appIn(name) != null)
      ? await appsById(phone)
      : const <String, PhoneApp>{};
  await allowOnly(
    agents,
    routineId,
    may,
    labelOf: (it) {
      final app = named[it.appId]?.name ?? it.appId;
      return switch (it.person) {
        null => words.routinesAppsUsing(app),
        final person => words.routinesAppsWriting(person, app),
      };
    },
  );
}
