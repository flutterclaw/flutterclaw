import 'package:meta/meta.dart';

import 'ability.dart';
import 'body.dart';
import 'clock_app.dart';
import 'everyday.dart';
import 'papers.dart';
import 'personal.dart';
import 'phone_error.dart';
import 'pictures.dart';
import 'place.dart';
import 'screen_control.dart';
import 'web_view.dart';

/// This phone, as agents can use it.
///
/// The app implements it with the functions of the system, in the isolate of the
/// user interface. It asks the user for nothing but the permissions of the
/// system; whether an agent may do something was decided before.
///
/// Methods throw [PhoneUnavailable] and [PhoneFailed] and nothing else. Those of
/// an ability that is not in [abilities] throw [PhoneUnavailable].
abstract interface class Phone {
  PhoneFacts get facts;

  /// What this phone can do with its system and this edition of the app. It
  /// stays the same while the app runs.
  Set<PhoneAbility> get abilities;

  /// Whether the user has the app in front of them.
  bool get isOnScreen;

  /// Latest known. Nothing is shown to the user.
  PermissionState permission(PhoneAbility ability);

  /// Shows the question of the system if there is one left, and returns what is
  /// the case afterwards.
  Future<PermissionState> request(PhoneAbility ability);

  /// Emits when [isOnScreen] or a [permission] changed. Broadcast.
  Stream<void> get changes;

  /// Measures now.
  Future<PhoneReadings> readings();

  Calendars get calendars;
  Reminders get reminders;
  AddressBook get contacts;
  Locator get locator;
  HealthRecords get health;
  Motion get motion;
  Camera get camera;
  PhotoLibrary get photos;
  ClockApp get clock;
  PostedNotices get notifications;
  Messages get messages;
  Clipboard get clipboard;
  Player get player;
  Doors get doors;
  Apps get apps;
  Shortcuts get shortcuts;
  ScreenControl get screen;

  /// Null where there is none.
  WebViews? get webViews;
  Papers? get papers;
}

@immutable
final class PhoneFacts {
  const PhoneFacts({
    required this.id,
    required this.name,
    required this.model,
    required this.isAndroid,
    required this.systemVersion,
    required this.appVersion,
    required this.appBuild,
    required this.language,
    required this.architecture,
  });

  /// Random and permanent for this installation: 32 small hexadecimal digits.
  final String id;

  /// The name the user gave the phone, or else its model.
  final String name;
  final String model;
  final bool isAndroid;
  final String systemVersion;
  final String appVersion;
  final String appBuild;

  /// Such as `es-AR`.
  final String language;

  /// `arm64`, `arm` or `x64`.
  final String architecture;

  String get system => isAndroid ? 'Android' : 'iOS';
}

enum PhoneNetwork { none, wifi, cellular, wired, other }

enum Heat { normal, warm, hot, critical }

@immutable
final class PhoneReadings {
  const PhoneReadings({
    required this.network,
    this.battery,
    this.isCharging = false,
    this.isFull = false,
    this.isPowerSaving = false,
    this.isMetered = false,
    this.heat = Heat.normal,
    this.storageTotal,
    this.storageFree,
    this.memoryTotal,
    this.memoryFree,
    this.isMemoryLow = false,
    this.lowMemoryLimit,
    this.isDozing = false,
    this.upSince,
  });

  final PhoneNetwork network;

  /// Between 0 and 1. Null when unknown.
  final double? battery;
  final bool isCharging;
  final bool isFull;
  final bool isPowerSaving;

  /// Whether data costs money.
  final bool isMetered;
  final Heat heat;

  /// In bytes, like the others.
  final int? storageTotal;
  final int? storageFree;
  final int? memoryTotal;
  final int? memoryFree;
  final bool isMemoryLow;

  /// Free bytes below which the system ends apps. Android only.
  final int? lowMemoryLimit;

  /// Whether the system sleeps and holds apps back. Android only.
  final bool isDozing;
  final DateTime? upSince;
}

extension PhoneAccess on Phone {
  /// Makes sure that [ability] can be used now, and asks the user for the
  /// permission of the system if it was never asked for.
  Future<void> ensure(PhoneAbility ability) async {
    if (!abilities.contains(ability)) {
      throw PhoneUnavailable(
        Obstacle.unsupported,
        'This phone does not offer ${ability.words}.',
      );
    }
    var state = permission(ability);
    if (state == PermissionState.notAsked) {
      if (!isOnScreen) {
        throw PhoneUnavailable(
          Obstacle.needsScreen,
          'The user has not decided yet whether the app may use '
          '${ability.words}. Ask them to open FlutterClaw and try again.',
        );
      }
      state = await request(ability);
    }
    switch (state) {
      case PermissionState.granted || PermissionState.limited:
        return;
      case PermissionState.notAsked:
        throw PhoneUnavailable(
          Obstacle.dismissed,
          'The phone asked the user whether the app may use ${ability.words}, '
          'and got no answer. Ask them before you try again.',
        );
      case PermissionState.denied:
        throw PhoneUnavailable(
          Obstacle.notAllowed,
          'The user does not allow the app to use ${ability.words}. They can '
          'change that in the settings of the phone, under FlutterClaw.',
        );
    }
  }
}

extension AbilityWords on PhoneAbility {
  /// For sentences a model reads.
  String get words => switch (this) {
    PhoneAbility.calendar => 'the calendar',
    PhoneAbility.reminders => 'reminders',
    PhoneAbility.contacts => 'contacts',
    PhoneAbility.location => 'the location',
    PhoneAbility.health => 'health data',
    PhoneAbility.motion => 'motion data',
    PhoneAbility.photos => 'photos',
    PhoneAbility.camera => 'the camera',
    PhoneAbility.alarms => 'alarms and timers',
    PhoneAbility.notifications => 'notifications of other apps',
    PhoneAbility.notices => 'notifications',
    PhoneAbility.messages => 'texts and calls',
    PhoneAbility.clipboard => 'the clipboard',
    PhoneAbility.media => 'media playback',
    PhoneAbility.status => 'its status',
    PhoneAbility.apps => 'the list of apps',
    PhoneAbility.shortcuts => 'shortcuts',
    PhoneAbility.screen => 'screen control',
    PhoneAbility.shell => 'a shell',
  };
}
