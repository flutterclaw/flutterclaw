import 'package:fc_core/fc_core.dart';

import '../../phone/personal.dart';
import '../phone_tool.dart';
import '../support/output.dart';

/// A reminder as a model reads it.
Map<String, Object?> reminderJson(Reminder reminder, LocalZone zone) {
  final due = reminder.due;
  final done = reminder.completedAt;
  return withoutNulls({
    'id': reminder.id,
    'title': cut(reminder.title, 500),
    'list': reminder.listTitle,
    'notes': present(cut(reminder.notes, 500)),
    if (due != null) 'due': reminder.hasTime ? zone.text(due) : zone.day(due),
    if (reminder.urgency != Urgency.none) 'priority': reminder.urgency.name,
    if (done != null) 'completed_at': zone.text(done),
  });
}
