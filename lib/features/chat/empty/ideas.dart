import 'package:fc_client/fc_client.dart';

/// What an agent could do first.
enum Idea { meet, day, photo, search, remind, file, write, can }

/// At most four ideas, the most personal first, and only those the agent can
/// carry out with what it has.
///
/// [tools] are the names of the tools it can use right now. Null when the machine
/// does not tell; then nothing is offered that depends on one. An agent that has
/// nothing in its memory about the user, as a new one, offers to ask.
List<Idea> ideasFor({
  required MachineInfo info,
  required Set<String>? tools,
  required bool? seesImages,
  bool knowsUser = true,
}) {
  final has = tools ?? const <String>{};
  return [
    if (!knowsUser && has.contains('memory')) Idea.meet,
    if (has.contains('calendar')) Idea.day,
    if (info.can(Ability.attachments) && (seesImages ?? false)) Idea.photo,
    if (has.contains('web_search')) Idea.search,
    // A reminder needs no routine, and a routine can remind as well.
    if (has.contains('notify') ||
        has.contains('cronjob_manage') ||
        (tools == null && info.can(Ability.routines)))
      Idea.remind,
    if (info.can(Ability.attachments)) Idea.file,
    Idea.write,
    Idea.can,
  ].take(4).toList();
}

/// The word for the time of the day in a greeting. Anything else is the night.
String partOfDay(DateTime now) => switch (now.hour) {
  >= 5 && < 12 => 'morning',
  >= 12 && < 18 => 'afternoon',
  >= 18 && < 23 => 'evening',
  _ => 'night',
};
