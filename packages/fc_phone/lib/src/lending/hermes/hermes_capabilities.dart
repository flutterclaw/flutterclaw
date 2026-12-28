import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_gate.dart';
import '../../consent/lending_refused.dart';
import '../../consent/lending_store.dart';
import '../../phone/phone.dart';
import '../../phone/phone_error.dart';
import '../../tools/support/local_zone.dart';
import '../../tools/support/tool_error.dart';
import '../lending_failure.dart';
import '../loan_activity.dart';
import 'hermes_alarms.dart';
import 'hermes_body.dart';
import 'hermes_calendar.dart';
import 'hermes_people.dart';
import 'hermes_reminders.dart';

/// What all operations for the agents of one Hermes server need.
final class HermesDesk {
  const HermesDesk({
    required this.phone,
    required this.gate,
    required this.store,
    required this.clock,
    required this.zone,
    required this.phrases,
  });

  final Phone phone;
  final LendingGate gate;
  final LendingStore store;
  final Clock clock;
  final LocalZone zone;
  final PhrasesNow phrases;

  /// For the cards.
  Phrases get say => phrases();
}

/// One request of an agent, with what it was told it may use.
final class HermesCall {
  const HermesCall(this.borrower, this.sharing, this.cancel, this.begin);

  final Borrower borrower;
  final DeviceSharing sharing;
  final CancelToken cancel;

  /// See [DeviceCapabilities.execute].
  final Future<void> Function() begin;
}

/// Carries out the operations of the mobile connector, each through the gate.
final class HermesCapabilities implements DeviceCapabilities {
  HermesCapabilities(this._desk, this._activity, this._borrowerOf);

  final HermesDesk _desk;
  final LoanActivity _activity;

  /// Whose sharing it is. Null for one that was not made here.
  final Borrower? Function(DeviceSharing sharing) _borrowerOf;

  late final HermesCalendar _calendar = HermesCalendar(_desk);
  late final HermesReminders _reminders = HermesReminders(_desk);
  late final HermesBody _body = HermesBody(_desk);
  late final HermesPeople _people = HermesPeople(_desk);
  late final HermesAlarms _alarms = HermesAlarms(_desk);

  @override
  Future<DeviceData> execute(
    DeviceOperation operation,
    DeviceSharing sharing,
    CancelToken cancel, {
    required Future<void> Function() begin,
  }) => _activity.during(() async {
    final borrower = _borrowerOf(sharing);
    if (borrower == null) {
      throw const CapabilityUnavailable(
        'The user is changing what they share. Try again in a moment.',
      );
    }
    final call = HermesCall(borrower, sharing, cancel, begin);
    try {
      return await switch (operation) {
        ReadEvents() => _calendar.read(operation, call),
        CreateEvent() => _calendar.create(operation, call),
        ReadReminders() => _reminders.read(operation, call),
        CreateReminder() => _reminders.create(operation, call),
        UpdateReminder() => _reminders.update(operation, call),
        CompleteReminder() => _reminders.complete(operation, call),
        ReadHealth() => _body.read(operation, call),
        LogHealth() => _body.log(operation, call),
        ReadLocation() => _people.locate(call),
        SearchContacts() => _people.search(operation, call),
        ReadAlarms() => _alarms.list(call),
        CreateAlarm() => _alarms.create(operation, call),
        StartTimer() => _alarms.startTimer(operation, call),
        CancelAlarm() => _alarms.cancel(operation, call),
      };
    } on LendingRefused catch (refused) {
      throw CapabilityUnavailable(refused.message);
    } on PhoneUnavailable catch (error) {
      throw CapabilityUnavailable(error.message);
    } on PhoneFailed catch (error) {
      throw CapabilityFailed(error.message);
    } on LendingFailure catch (error) {
      throw CapabilityFailed(error.message);
    } on PhoneToolError catch (error) {
      throw CapabilityFailed(error.message);
    }
  });
}

/// The most a result may have, a little below what the server accepts.
const int hermesRoom = 120000;

/// The size of [data] as the server measures it, which writes everything
/// outside ASCII as `\uXXXX`.
int hermesSizeOf(DeviceData data) {
  var size = 0;
  for (final unit in canonicalJson(data.toJson()).codeUnits) {
    size += unit < 128 ? 1 : 6;
  }
  return size;
}

/// The result of [make] with the longest notes that fit, and with fewer than
/// [count] items only if they do not fit without notes either.
T fittingPage<T extends DeviceData>(
  int count,
  T Function(int count, int notes) make,
) {
  for (final notes in const [2000, 500, 100]) {
    final data = make(count, notes);
    if (hermesSizeOf(data) <= hermesRoom) return data;
  }
  var items = count;
  while (true) {
    final data = make(items, 0);
    if (items <= 1 || hermesSizeOf(data) <= hermesRoom) return data;
    items = items * 2 ~/ 3;
  }
}

/// [text] with at most [max] characters. Null when there is nothing to say.
String? notesOf(String? text, int max) =>
    text == null || text.isEmpty || max == 0 ? null : shortened(text, max);
