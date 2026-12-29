import 'dart:async';

import '../phone/ability.dart';
import '../phone/planned_notices.dart';
import 'fake_control.dart';

/// Keeps reminders and never shows one. The times are those of UTC.
final class FakePlannedNotices implements PlannedNotices {
  FakePlannedNotices(this._control);

  final FakeControl _control;
  final StreamController<void> _changes = StreamController.broadcast(
    sync: true,
  );

  final List<PlannedNotice> kept = [];

  /// What [kept] was made from.
  final List<NoticePlan> plans = [];

  /// Whether the user allows alarms to the minute.
  bool isExact = true;
  int openedSettings = 0;

  @override
  Future<List<PlannedNotice>> all() async {
    await _control.enter('plannedNotices.all');
    return List.of(kept)..sort((a, b) => a.next.compareTo(b.next));
  }

  @override
  Future<PlannedNotice> add(NoticePlan plan) async {
    await _control.enter('plannedNotices.add', of: PhoneAbility.notices);
    plans.add(plan);
    final notice = PlannedNotice(
      id: _control.nextId('reminder'),
      title: plan.title,
      body: plan.body,
      next: plan.at ?? _next(plan),
      askedBy: plan.askedBy,
      time: plan.time,
      weekdays: plan.weekdays,
      about: plan.about,
    );
    kept.add(notice);
    _changes.add(null);
    return notice;
  }

  DateTime _next(NoticePlan plan) {
    final now = _control.clock.now().toUtc();
    final time = plan.time!;
    for (var day = now.day; ; day++) {
      final at = DateTime.utc(now.year, now.month, day, time.hour, time.minute);
      if (at.isAfter(now) && plan.weekdays.contains(at.weekday)) return at;
    }
  }

  @override
  Future<void> cancel(String id) async {
    await _control.enter('plannedNotices.cancel', arguments: {'id': id});
    kept.removeWhere((notice) => notice.id == id);
    _changes.add(null);
  }

  @override
  Future<bool> areExact() async => isExact;

  @override
  Future<void> openExactSetting() async => openedSettings++;

  @override
  Stream<void> get changes => _changes.stream;
}
