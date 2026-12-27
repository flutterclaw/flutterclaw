import 'package:fc_core/fc_core.dart' show Phrases;

import '../../phone/personal.dart' show Urgency;

String urgencyLine(Phrases say, Urgency urgency) => switch (urgency) {
  Urgency.none => say('Priority: none'),
  Urgency.low => say('Priority: low'),
  Urgency.medium => say('Priority: medium'),
  Urgency.high => say('Priority: high'),
};
