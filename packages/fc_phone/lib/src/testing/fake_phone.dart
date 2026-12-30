import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../phone/ability.dart';
import '../phone/phone.dart';
import '../phone/pictures.dart';
import 'fake_control.dart';
import 'fake_doors.dart';
import 'fake_everyday.dart';
import 'fake_health.dart';
import 'fake_papers.dart';
import 'fake_personal.dart';
import 'fake_pictures.dart';
import 'fake_planned_notices.dart';
import 'fake_screen.dart';
import 'fake_web.dart';

/// A [Phone] in memory.
///
/// Fill its parts, decide what the user does, then look at [calls] and at what
/// the parts recorded. Every permission is granted unless [setPermission] says
/// otherwise. An operation without its ability or permission throws, so that
/// code which forgets `ensure` fails its test.
///
/// Call [dispose] at the end of a test to delete its temporary files.
final class FakePhone implements Phone {
  FakePhone({
    bool isAndroid = true,
    Set<PhoneAbility>? abilities,
    Clock? time,
    PhoneFacts? facts,
  }) : facts = facts ?? _factsOf(isAndroid),
       time = time ?? ManualClock(DateTime.utc(2027, 1, 4, 9)) {
    _control = FakeControl(
      clock: this.time,
      abilities: abilities ?? abilitiesOf(isAndroid: this.facts.isAndroid),
    );
  }

  /// What the app offers on each system.
  static Set<PhoneAbility> abilitiesOf({required bool isAndroid}) =>
      {...PhoneAbility.values}..removeAll(
        isAndroid
            ? const [PhoneAbility.reminders, PhoneAbility.shortcuts]
            : const [
                PhoneAbility.notifications,
                PhoneAbility.apps,
                PhoneAbility.screen,
                PhoneAbility.shell,
              ],
      );

  static PhoneFacts _factsOf(bool isAndroid) => PhoneFacts(
    id: '0123456789abcdef0123456789abcdef',
    name: 'Test phone',
    model: isAndroid ? 'Pixel 9' : 'iPhone 17',
    isAndroid: isAndroid,
    systemVersion: isAndroid ? '16' : '26.1',
    appVersion: '2.0.0',
    appBuild: '100',
    language: 'en-US',
    architecture: 'arm64',
  );

  /// What time it is for the phone: stamps of pictures, completions, alarms.
  final Clock time;

  @override
  final PhoneFacts facts;

  late final FakeControl _control;
  final StreamController<void> _changes = StreamController.broadcast(
    sync: true,
  );
  bool _onScreen = true;

  /// What the user answers when the system asks them for a permission; granted
  /// where nothing is said.
  final Map<PhoneAbility, PermissionState> userAnswers = {};

  /// The permissions the user was asked for.
  final List<PhoneAbility> requested = [];

  /// The switches that the user was led to for an agent.
  final List<PhoneAbility> shownWays = [];

  PhoneReadings state = const PhoneReadings(
    network: PhoneNetwork.wifi,
    battery: 0.8,
    storageTotal: 128000000000,
    storageFree: 64000000000,
    memoryTotal: 8000000000,
    memoryFree: 3000000000,
  );

  @override
  late final FakeCalendars calendars = FakeCalendars(_control);
  @override
  late final FakeReminders reminders = FakeReminders(_control);
  @override
  late final FakeContacts contacts = FakeContacts(_control);
  @override
  late final FakeLocator locator = FakeLocator(_control);
  @override
  late final FakeHealth health = FakeHealth(_control);
  @override
  late final FakeMotion motion = FakeMotion(_control);
  @override
  late final FakeCamera camera = FakeCamera(_control);
  @override
  late final FakePhotos photos = FakePhotos(_control);
  @override
  late final FakeClockApp clock = FakeClockApp(
    _control,
    canList: !facts.isAndroid,
  );
  @override
  late final FakeNotices notifications = FakeNotices(_control);
  @override
  late final FakePlannedNotices plannedNotices = FakePlannedNotices(_control);
  @override
  late final FakeMessages messages = FakeMessages(_control);
  @override
  late final FakeClipboard clipboard = FakeClipboard(_control);
  @override
  late final FakePlayer player = FakePlayer(_control);
  @override
  late final FakeDoors doors = FakeDoors(_control);
  @override
  late final FakeApps apps = FakeApps(_control);
  @override
  late final FakeShortcuts shortcuts = FakeShortcuts(_control);
  @override
  late final FakeScreen screen = FakeScreen(_control);

  /// Set to null for a phone without them.
  @override
  late FakeWebViews? webViews = FakeWebViews(_control);
  @override
  late FakePapers? papers = FakePapers(_control);

  @override
  Set<PhoneAbility> get abilities => _control.abilities;

  @override
  bool get isOnScreen => _onScreen;

  set isOnScreen(bool value) {
    if (value == _onScreen) return;
    _onScreen = value;
    _changes.add(null);
  }

  @override
  PermissionState permission(PhoneAbility ability) =>
      _control.permission(ability);

  void setPermission(PhoneAbility ability, PermissionState state) {
    _control.permissions[ability] = state;
    _changes.add(null);
  }

  /// Abilities behind a switch in the settings that is off, and why.
  final Map<PhoneAbility, SwitchState> switches = {};

  @override
  SwitchState? switchOf(PhoneAbility ability) => switches[ability];

  @override
  Future<PermissionState> request(PhoneAbility ability) async {
    requested.add(ability);
    await _control.enter('request', arguments: {'ability': ability});
    final current = permission(ability);
    // A page that opens is no answer.
    if (current != PermissionState.notAsked || switches.containsKey(ability)) {
      return current;
    }
    final answer = userAnswers[ability] ?? PermissionState.granted;
    setPermission(ability, answer);
    return answer;
  }

  @override
  Future<PermissionState> showWayTo(PhoneAbility ability) async {
    shownWays.add(ability);
    return permission(ability);
  }

  @override
  Stream<void> get changes => _changes.stream;

  /// Whether anybody still listens to [changes].
  bool get hasListeners => _changes.hasListener;

  @override
  Future<PhoneReadings> readings() async {
    await _control.enter('readings', of: PhoneAbility.status);
    return state;
  }

  /// Everything that was asked of the phone, in order.
  List<PhoneCall> get calls => _control.calls;

  List<String> get called => [for (final call in calls) call.name];

  /// Makes [call] throw [error], for ever or the next [times] times.
  void fail(String call, Exception error, {int? times}) =>
      _control.fail(call, error, times: times);

  void heal(String call) => _control.heal(call);

  /// Makes [call] wait until the returned completer completes, as when the
  /// user is looking at a sheet.
  Completer<void> hold(String call) => _control.hold(call);

  /// A temporary file of the phone, as its functions return them.
  PhoneFile file(
    List<int> bytes, {
    String name = 'file.bin',
    String mimeType = 'application/octet-stream',
  }) => _control.file(bytes, name: name, mimeType: mimeType);

  /// Temporary files that nobody has moved or deleted.
  List<String> get leftovers => _control.leftovers;

  void dispose() => _control.dispose();
}
