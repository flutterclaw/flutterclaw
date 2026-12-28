import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../words/words.dart';
import 'schedule/machine_clock.dart';
import 'schedule/zones.dart';
import 'schedule_words.dart';

/// Where the clock of a schedule is, and how well it is kept there.
final class ClockPlace {
  /// [timeZone] is the one written in the schedule, and [routines] are all of
  /// [machine].
  factory ClockPlace(
    Machine machine,
    Iterable<Routine> routines, {
    required String? timeZone,
    required bool isAndroid,
  }) => ClockPlace._(
    machine,
    timeZone,
    timeZone == null ? clockOf(machine, routines) : RoutineZone.named(timeZone),
    isAndroid: isAndroid,
  );

  const ClockPlace._(
    this.machine,
    this.timeZone,
    this.zone, {
    required this.isAndroid,
  });

  final Machine machine;
  final String? timeZone;

  /// Null when it is not known what the clock shows.
  final RoutineZone? zone;

  /// The system of this phone.
  final bool isAndroid;

  bool get _isPhone => machine.kind == MachineKind.phone;

  /// What the clock there shows at [at], or null when it is the same as here.
  String? there(Words words, When when, DateTime at) {
    final zone = this.zone;
    if (zone == null || zone.offsetAt(at) == RoutineZone.phone.offsetAt(at)) {
      return null;
    }
    final wall = zone.wallClock(at);
    final local = at.toLocal();
    final time = words.clock(when, wall.hour, wall.minute);
    final said = wall.day == local.day
        ? time
        // Such as Sunday here and still Saturday there.
        : words.routinesFacts(
            words.begin(words.weekdayName(wall.weekday)),
            time,
          );
    return switch (timeZone) {
      final name? => words.routinesInPlace(said, words.placeOf(name)),
      null => words.routinesThere(said, machine.nameFor(words)),
    };
  }

  /// That the times are those of another clock, when they may be.
  String? note(BuildContext context, DateTime now) {
    final words = context.words;
    if (timeZone case final name?) {
      return words.foreignPlace(RunByCron('* * * * *', timeZone: name), now) ==
              null
          ? null
          : words.routinesZoneNote(words.placeOf(name));
    }
    return zone == RoutineZone.phone
        ? null
        : words.routinesByClockOf(machine.nameWithin(context));
  }

  /// How late it can be, which only this phone is. With [advice] also what helps,
  /// while there is a choice.
  String? latenessNote(Words words, {bool advice = false}) => !_isPhone
      ? null
      : isAndroid
      ? words.routinesLateAndroid
      : advice
      ? joinSentences([words.routinesLateIos, words.routinesLateElsewhere])
      : words.routinesLateIos;
}
