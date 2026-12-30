import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Shortcuts;

import 'body/health.dart';
import 'body/health_access.dart';
import 'body/health_catalog.dart';
import 'body/health_store.dart';
import 'body/motion.dart';
import 'camera/camera.dart';
import 'camera/camera_hardware.dart';
import 'camera/capture_show.dart';
import 'camera/photos.dart';
import 'camera/picker.dart';
import 'camera/picture_files.dart';
import 'camera/stage_host.dart';
import 'camera/temp_files.dart';
import 'clock/clock_app.dart';
import 'everyday/apps.dart';
import 'everyday/clipboard.dart';
import 'everyday/doors.dart';
import 'everyday/messages.dart';
import 'everyday/opening_reach.dart';
import 'everyday/planned_notices.dart';
import 'everyday/player.dart';
import 'everyday/playing_board.dart';
import 'everyday/posted_notices.dart';
import 'everyday/readings.dart';
import 'everyday/shortcuts.dart';
import 'facts.dart';
import 'outside/file_picking.dart';
import 'outside/share_sheet.dart';
import 'papers/phone_papers.dart';
import 'permissions/abilities.dart';
import 'permissions/device_permissions.dart';
import 'permissions/guard.dart';
import 'permissions/plugin_permissions.dart';
import 'permissions/screen_presence.dart';
import 'permissions/system_sources.dart';
import 'personal/calendar_store.dart';
import 'personal/calendars.dart';
import 'personal/contact_store.dart';
import 'personal/contacts.dart';
import 'personal/reminders.dart';
import 'place/location_source.dart';
import 'place/locator.dart';
import 'screen/phone_screen_control.dart';
import 'speech/phone_speech.dart';
import 'speech/sound.dart';
import 'web/inapp_engine.dart';
import 'web/kept_sign_ins.dart';
import 'web/phone_web_views.dart';
import 'web/web_page.dart';

/// This phone, over the plugins and fc_native.
///
/// The app wraps its pages in [wrap], or the camera cannot be used by agents.
final class PhoneOnDevice implements Phone {
  PhoneOnDevice({
    required this.facts,
    required this.abilities,
    required this.calendars,
    required this.reminders,
    required this.contacts,
    required this.locator,
    required this.health,
    required this.motion,
    required this.camera,
    required this.photos,
    required this.clock,
    required this.notifications,
    required this.plannedNotices,
    required this.messages,
    required this.clipboard,
    required this.player,
    required this.doors,
    required this.apps,
    required this.shortcuts,
    required this.screen,
    required this._readings,
    required this._permissions,
    required this._explainScreen,
    required this._presence,
    required this._changes,
    required this._stage,
    this.webViews,
    this.papers,
    this._closers = const [],
  });

  /// Puts the phone together. It asks fc_native what the phone is and reads
  /// the permissions in the background; [changes] tells when they are known.
  ///
  /// [directory] keeps what outlives the app. [navigator] shows the web pages
  /// that agents hand to the user, and none while the app [isLocked]. [speech], [sound], [files], [sheet] and
  /// [pickers] are those of the app, because the system has only one of each.
  /// The rest are its words and settings.
  static Future<PhoneOnDevice> create({
    required Directory directory,
    required KeptSignIns signIns,
    required NavigatorState? Function() navigator,
    required bool Function() isLocked,
    required PhoneSpeech speech,
    required SoundDesk sound,
    required TemporaryFiles files,
    required ShareSheet sheet,
    required SystemPickers pickers,
    required bool Function() showsContent,
    required NoticeAgent? Function(String name) agentOf,
    required String Function(String agent) hiddenText,
    required ScreenBarLabels Function() screenLabels,
    required bool Function() mayWakeScreen,
    required void Function() explainScreen,
    required BoardWords Function() soundLabels,
    Native? native,
    Clock clock = const SystemClock(),
  }) async {
    final binding = WidgetsFlutterBinding.ensureInitialized();
    final system = native ?? Native.platform();
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final info = await infoOf(system.system);
    final facts = phoneFacts(
      info: info,
      id: await installationId(directory),
      isAndroid: isAndroid,
      language: binding.platformDispatcher.locale.toLanguageTag(),
      abi: Abi.current(),
    );
    final abilities = Set<PhoneAbility>.unmodifiable(
      abilitiesOf(info, isAndroid: isAndroid).difference(
        await lackingHere(
          isAndroid: isAndroid,
          device: system.device,
          hasHealth: hasHealthKit,
        ),
      ),
    );

    final changes = StreamController<void>.broadcast();
    void changed() {
      if (!changes.isClosed) changes.add(null);
    }

    late final DevicePermissions permissions;
    late final OpeningReach reach;
    final presence = ScreenPresence(
      binding: binding,
      onChange: changed,
      onReturn: () {
        unawaited(permissions.refresh());
        unawaited(reach.refresh());
      },
    );
    bool isOnScreen() => presence.isOnScreen && !isLocked();
    reach = OpeningReach(
      system.screen,
      isOnScreen: isOnScreen,
      onChange: changed,
    );

    final specs = healthSpecs(isAndroid: isAndroid, osVersion: info.osVersion);
    final healthStore = SystemHealthStore(isAndroid: isAndroid);
    final healthAccess = HealthAccess(
      store: healthStore,
      specs: specs,
      isAndroid: isAndroid,
    );
    permissions = DevicePermissions(
      sources: systemSources(
        abilities: abilities,
        isAndroid: isAndroid,
        native: system,
        plugins: const SystemPluginPermissions(),
        health: healthAccess,
      ),
      isOnScreen: isOnScreen,
      onChange: changed,
    );

    // The owner can switch it on while nobody looks at the app, and an agent
    // that waits for it is told at once.
    final screenAccess = abilities.contains(PhoneAbility.screen)
        ? system.screen.events.listen((event) {
            if (event is! ScreenAccessChanged) return;
            unawaited(permissions.refresh());
            unawaited(reach.refresh());
          })
        : null;

    final pictures = PictureFiles(files);
    final stage = StageController();
    final picker = SystemImagePicker();
    final player = PhonePlayer(
      speech: speech,
      sound: sound,
      device: system.device,
      board: PlayingBoard(
        system.playing,
        showsContent: showsContent,
        words: soundLabels,
      ),
    );

    final plannedNotices = PhonePlannedNotices(
      system,
      showsContent: showsContent,
      hiddenText: hiddenText,
      clock: clock,
    );
    final webViews = PhoneWebViews(
      engine: InAppEngine(
        isAndroid: isAndroid,
        pixelRatio: () =>
            binding.platformDispatcher.views.first.devicePixelRatio,
      ),
      show: showWebPage(navigator),
      files: files,
      isOnScreen: isOnScreen,
      memoryWarnings: presence.memoryWarnings,
      signIns: signIns,
    );

    unawaited(permissions.refresh());
    unawaited(reach.refresh());
    unawaited(files.tidy());
    return PhoneOnDevice(
      facts: facts,
      abilities: abilities,
      calendars: DeviceCalendars(
        store: const SystemCalendarStore(),
        isAndroid: isAndroid,
        abilities: abilities,
      ),
      reminders: DeviceReminders(device: system.device, abilities: abilities),
      contacts: DeviceContacts(
        store: const SystemContactStore(),
        isAndroid: isAndroid,
        abilities: abilities,
      ),
      locator: DeviceLocator(
        source: SystemLocationSource(isAndroid: isAndroid, clock: clock),
        isAndroid: isAndroid,
        isOnScreen: isOnScreen,
        abilities: abilities,
        clock: clock,
      ),
      health: DeviceHealth(
        store: healthStore,
        access: healthAccess,
        specs: specs,
        abilities: abilities,
        isOnScreen: isOnScreen,
        onAsked: permissions.refresh,
        clock: clock,
      ),
      motion: DeviceMotion(
        device: system.device,
        abilities: abilities,
        clock: clock,
      ),
      camera: DeviceCamera(
        hardware: const SystemCameraHardware(),
        stage: stage,
        picker: picker,
        files: pictures,
        abilities: abilities,
        isOnScreen: isOnScreen,
        isMicrophoneInUse: () => speech.isHearing,
        clock: clock,
      ),
      photos: DevicePhotos(
        device: system.device,
        picker: picker,
        files: pictures,
        abilities: abilities,
        isOnScreen: isOnScreen,
      ),
      clock: DeviceClockApp(
        device: system.device,
        isAndroid: isAndroid,
        abilities: abilities,
        clock: clock,
      ),
      notifications: PhonePostedNotices(system.posted),
      plannedNotices: plannedNotices,
      messages: PhoneMessages(system.device, isOnScreen: isOnScreen),
      clipboard: PhoneClipboard(isOnScreen: isOnScreen),
      player: player,
      doors: PhoneDoors(
        system,
        files: files,
        sheet: sheet,
        pickers: pickers,
        isAndroid: isAndroid,
        reach: reach,
        showsContent: showsContent,
        agentOf: agentOf,
        hiddenText: hiddenText,
      ),
      apps: PhoneApps(system.screen, system.intents),
      shortcuts: PhoneShortcuts(system.system, isOnScreen: isOnScreen),
      papers: PhonePapers(NativePaperReader(system.papers), files: files),
      screen: PhoneScreenControl(
        system.screen,
        files: files,
        labels: screenLabels,
        mayWake: mayWakeScreen,
      ),
      webViews: webViews,
      readings: () => readPhone(
        system.system,
        isAndroid: isAndroid,
        now: () => clock.now().toLocal(),
      ),
      permissions: permissions,
      explainScreen: explainScreen,
      presence: presence,
      changes: changes,
      stage: stage,
      closers: [
        webViews.close,
        player.close,
        plannedNotices.close,
        ?screenAccess?.cancel,
      ],
    );
  }

  @override
  final PhoneFacts facts;
  @override
  final Set<PhoneAbility> abilities;
  @override
  final Calendars calendars;
  @override
  final Reminders reminders;
  @override
  final AddressBook contacts;
  @override
  final Locator locator;
  @override
  final HealthRecords health;
  @override
  final Motion motion;
  @override
  final Camera camera;
  @override
  final PhotoLibrary photos;
  @override
  final ClockApp clock;
  @override
  final PostedNotices notifications;
  @override
  final PhonePlannedNotices plannedNotices;
  @override
  final Messages messages;
  @override
  final Clipboard clipboard;
  @override
  final Player player;
  @override
  final Doors doors;
  @override
  final Apps apps;
  @override
  final Shortcuts shortcuts;
  @override
  final ScreenControl screen;
  @override
  final WebViews? webViews;
  @override
  final Papers? papers;

  final Future<PhoneReadings> Function() _readings;
  final DevicePermissions _permissions;
  final void Function() _explainScreen;
  final ScreenPresence _presence;
  final StreamController<void> _changes;
  final StageController _stage;

  /// What has to be undone when the phone is not needed any more.
  final List<Future<void> Function()> _closers;

  /// The camera page above [child], which is the whole app.
  Widget wrap(BuildContext context, Widget child) =>
      CameraStageHost(controller: _stage, child: child);

  @override
  bool get isOnScreen => _presence.isOnScreen;

  @override
  PermissionState permission(PhoneAbility ability) => _permissions.of(ability);

  @override
  SwitchState? switchOf(PhoneAbility ability) => _permissions.switchOf(ability);

  @override
  Future<PermissionState> request(PhoneAbility ability) =>
      guard('ask for ${ability.words}', () async {
        requireAbility(abilities, ability);
        return _permissions.request(ability);
      });

  /// Google Play wants the user to read what an agent does in other apps, and
  /// where the content of the screen goes, before they come to that switch.
  @override
  Future<PermissionState> showWayTo(PhoneAbility ability) async {
    if (ability != PhoneAbility.screen) return request(ability);
    await _permissions.refresh();
    final state = permission(ability);
    if (state != PermissionState.granted) _explainScreen();
    return state;
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<PhoneReadings> readings() => guard('measure', _readings);

  Future<void> close() async {
    await _presence.close();
    for (final closer in _closers) {
      await closer();
    }
    await _changes.close();
  }
}
