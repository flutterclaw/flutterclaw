import '../phone/ability.dart';
import '../phone/clock_app.dart';
import '../phone/everyday.dart';
import '../phone/phone_error.dart';
import 'fake_control.dart';

final class FakeClockApp implements ClockApp {
  FakeClockApp(this._control, {required this.canList});

  final FakeControl _control;

  @override
  bool canList;

  final List<PhoneAlarm> all = [];

  @override
  Future<List<PhoneAlarm>> alarms() async {
    await _control.enter('clock.alarms', of: PhoneAbility.alarms);
    if (!canList) {
      throw const PhoneUnavailable(
        Obstacle.unsupported,
        'The clock of this phone does not tell its alarms.',
      );
    }
    return List.of(all);
  }

  @override
  Future<PhoneAlarm?> set({
    DateTime? at,
    ClockTime? time,
    Set<int> weekdays = const {},
    String? label,
  }) async {
    await _control.enter(
      'clock.set',
      arguments: {'at': at, 'time': time, 'weekdays': weekdays, 'label': label},
      of: PhoneAbility.alarms,
    );
    if ((at == null) == (time == null)) {
      throw const PhoneFailed('Give either a moment or a time of day.');
    }
    var next = at;
    if (time != null) {
      final now = _control.clock.now().toLocal();
      var day = now.day;
      next = DateTime(now.year, now.month, day, time.hour, time.minute);
      while (!next!.isAfter(now) ||
          (weekdays.isNotEmpty && !weekdays.contains(next.weekday))) {
        next = DateTime(now.year, now.month, ++day, time.hour, time.minute);
      }
    }
    final alarm = PhoneAlarm(
      id: _control.nextId('alarm'),
      nextRing: next,
      time: time,
      weekdays: weekdays,
      label: label,
    );
    all.add(alarm);
    return canList ? alarm : null;
  }

  @override
  Future<PhoneAlarm?> startTimer(Duration duration, {String? label}) async {
    await _control.enter(
      'clock.startTimer',
      arguments: {'duration': duration, 'label': label},
      of: PhoneAbility.alarms,
    );
    final alarm = PhoneAlarm(
      id: _control.nextId('timer'),
      nextRing: _control.clock.now().add(duration),
      label: label,
      isTimer: true,
    );
    all.add(alarm);
    return canList ? alarm : null;
  }

  @override
  Future<void> cancel(String id) async {
    await _control.enter(
      'clock.cancel',
      arguments: {'id': id},
      of: PhoneAbility.alarms,
    );
    if (!canList) {
      throw const PhoneUnavailable(
        Obstacle.unsupported,
        'Alarms of this phone are removed in its clock app.',
      );
    }
    final index = all.indexWhere((alarm) => alarm.id == id);
    if (index < 0) throw const PhoneFailed('There is no such alarm.');
    all.removeAt(index);
  }
}

final class FakeNotices implements PostedNotices {
  FakeNotices(this._control);

  final FakeControl _control;
  final List<PostedNotice> posted = [];
  final List<String> opened = [];
  final List<({String key, String text})> replies = [];

  PostedNotice add(
    String app, {
    String? title,
    String? text,
    String? packageName,
    bool canReply = false,
    bool canDismiss = true,
    DateTime? postedAt,
  }) {
    final notice = PostedNotice(
      key: _control.nextId('notice'),
      app: app,
      packageName: packageName,
      postedAt: postedAt ?? _control.clock.now(),
      title: title,
      text: text,
      canReply: canReply,
      canDismiss: canDismiss,
    );
    posted.add(notice);
    return notice;
  }

  PostedNotice _find(String key) =>
      posted.where((notice) => notice.key == key).firstOrNull ??
      (throw const PhoneFailed('That notification is gone.'));

  @override
  Future<List<PostedNotice>> list() async {
    await _control.enter('notifications.list', of: PhoneAbility.notifications);
    return posted.toList()..sort((a, b) => b.postedAt.compareTo(a.postedAt));
  }

  @override
  Future<void> open(String key) async {
    await _control.enter(
      'notifications.open',
      arguments: {'key': key},
      of: PhoneAbility.notifications,
    );
    opened.add(_find(key).key);
  }

  @override
  Future<void> dismiss(String key) async {
    await _control.enter(
      'notifications.dismiss',
      arguments: {'key': key},
      of: PhoneAbility.notifications,
    );
    final notice = _find(key);
    if (!notice.canDismiss) {
      throw const PhoneFailed('That notification cannot be dismissed.');
    }
    posted.remove(notice);
  }

  @override
  Future<void> reply(String key, String text) async {
    await _control.enter(
      'notifications.reply',
      arguments: {'key': key, 'text': text},
      of: PhoneAbility.notifications,
    );
    if (!_find(key).canReply) {
      throw const PhoneFailed('That notification cannot be answered.');
    }
    replies.add((key: key, text: text));
  }
}

final class FakeMessages implements Messages {
  FakeMessages(this._control);

  final FakeControl _control;
  final List<({List<String> recipients, String text})> texts = [];
  final List<({List<String> to, String subject, String body})> emails = [];
  final List<String> calls = [];

  @override
  Future<void> writeText(List<String> recipients, String text) async {
    await _control.enter('messages.writeText', of: PhoneAbility.messages);
    texts.add((recipients: recipients, text: text));
  }

  @override
  Future<void> writeEmail({
    required List<String> to,
    String subject = '',
    String body = '',
  }) async {
    await _control.enter('messages.writeEmail', of: PhoneAbility.messages);
    emails.add((to: to, subject: subject, body: body));
  }

  @override
  Future<void> call(String number) async {
    await _control.enter(
      'messages.call',
      arguments: {'number': number},
      of: PhoneAbility.messages,
    );
    calls.add(number);
  }
}

final class FakeClipboard implements Clipboard {
  FakeClipboard(this._control);

  final FakeControl _control;
  String? content;

  @override
  Future<String?> read() async {
    await _control.enter('clipboard.read', of: PhoneAbility.clipboard);
    return content;
  }

  @override
  Future<void> write(String text) async {
    await _control.enter(
      'clipboard.write',
      arguments: {'text': text},
      of: PhoneAbility.clipboard,
    );
    content = text;
  }
}
