import '../system.g.dart';
import 'native_exception.dart';
import 'shared_events.dart';

/// The phone itself: its state, staying awake and available, and what opens
/// the app from outside.
abstract interface class NativeSystem {
  /// Broadcast. What happened before the first listener came is delivered to
  /// it, so listen before anything else.
  Stream<SystemEvent> get events;

  Future<NativeInfo> info();

  /// The country of the account of the app store, as three letters such as
  /// `CHN`. Null where the store does not say, and on Android.
  Future<String?> storeCountry();

  Future<NativeStatus> status();

  Future<NativeResources> resources();

  /// Whether a window exists. False when the service, an alarm or a button of a
  /// notification started the process; [UiAttached] follows when the user opens
  /// the app.
  Future<bool> hasUi();

  /// The purpose the app was opened with, once.
  Future<NativeLaunch?> takeLaunch();

  /// Keeps the phone awake for a piece of work. Renews a lease with the same
  /// id. [LeaseExpired] follows when the time ran out.
  Future<void> acquireLease(NativeLease lease);

  Future<void> reportProgress(
    String leaseId, {
    required int done,
    required int total,
    String subtitle = '',
  });

  Future<void> releaseLease(String leaseId);

  /// Asks to be woken once, instead of what was asked before. Null cancels it.
  /// The system chooses the moment: some minutes late on Android, more while the
  /// phone sleeps deeply, and on iOS whenever it likes.
  Future<void> scheduleWake(DateTime? at);

  /// Completes when the notification is visible. Fails with
  /// [NativeErrorCode.background] when Android does not allow it now.
  Future<void> startService(NativeServiceNotice notice);

  Future<void> updateService(NativeServiceNotice notice);

  Future<void> stopService();

  Future<bool> isServiceRunning();

  /// Whether the user has pressed *Stop*, maybe in an earlier process, and has
  /// not opened the app since.
  Future<bool> wasServiceStoppedByUser();

  Future<void> setServiceTriggers(NativeServiceTriggers triggers);

  /// How the service stays awake, until this is called again.
  Future<void> setServiceUpkeep(NativeServiceUpkeep upkeep);

  /// What else sounds in this app, for the silent sound that keeps an iPhone
  /// awake. [NativeSoundUse.none] also gives the audio session back. Nothing on
  /// Android.
  Future<void> setSoundUse(NativeSoundUse use);

  /// Since when and why the service runs. Null when it does not.
  Future<NativeServiceRun?> serviceRun();

  Future<NativeBackgroundLimits> backgroundLimits();

  /// Asks the user to leave the app out of the battery optimization, with a
  /// question of the system or with the page that has the switch. Nobody tells
  /// what the user chose: [backgroundLimits] knows it afterwards.
  Future<void> askForBatteryExemption();

  /// How the process before this one ended. Null where the system does not tell:
  /// on iOS, and before Android 11.
  Future<NativeExit?> lastExit();

  Future<void> openSettings(NativeSettingsPage page);

  /// Whether [clipboardFiles] would find something. Reads only what kinds of things
  /// were copied, so that no system asks the user or shows a notice.
  Future<bool> hasClipboardFiles();

  /// Copies the pictures and files on the clipboard to [directory]. Empty when the
  /// user has copied a text, even one with pictures in it: what comes first is what
  /// was copied. iOS asks the user when another app has put them there. Fails with
  /// [NativeErrorCode.notFound] when none can be read, also because the user said
  /// no, with [NativeErrorCode.tooLarge] for more than the app takes, and with
  /// [NativeErrorCode.background] while the app is not on the screen.
  Future<List<NativeFile>> clipboardFiles(String directory);

  /// Puts [text] on the clipboard. With [isSecret], as for a key, it is not shown
  /// in previews and not handed on to other devices, as far as the system can.
  Future<void> copyText(String text, {bool isSecret = false});

  Future<void> setKeepAwake(bool on);

  /// Turns the light of the screen down, for a page that stays on for hours. The
  /// brightness the user had is back with `false`, and while the app is not in
  /// front.
  Future<void> setScreenDimmed(bool on);

  Future<void> setPrivateScreen(bool on);

  Future<void> setShortcuts(List<NativeShortcut> shortcuts);

  Future<void> updateWidget(NativeWidgetState state);

  Future<void> setDirectory(
    List<NativeAgentEntry> agents,
    List<NativeRoutineEntry> routines,
  );

  Future<void> answerRequest(
    String id,
    NativeRequestOutcome outcome,
    String text,
  );

  Future<void> startDiscovery(String type);

  Future<void> stopDiscovery(String type);

  Future<void> announce({
    required String type,
    required String name,
    required int port,
    Map<String, String> txt = const {},
  });

  Future<void> stopAnnouncing();
}

final class PlatformSystem implements NativeSystem {
  PlatformSystem([SystemHostApi? api]) : _api = api ?? SystemHostApi();

  final SystemHostApi _api;
  late final _events = SharedEvents(_api.events);

  @override
  Stream<SystemEvent> get events => _events.stream;

  @override
  Future<NativeInfo> info() => calling(_api.info);

  @override
  Future<String?> storeCountry() => calling(_api.storeCountry);

  @override
  Future<NativeStatus> status() => calling(_api.status);

  @override
  Future<NativeResources> resources() => calling(_api.resources);

  @override
  Future<bool> hasUi() => calling(_api.hasUi, absent: () => true);

  @override
  Future<NativeLaunch?> takeLaunch() =>
      calling(_api.takeLaunch, absent: () => null);

  @override
  Future<void> acquireLease(NativeLease lease) =>
      wishing(() => _api.acquireLease(lease));

  @override
  Future<void> reportProgress(
    String leaseId, {
    required int done,
    required int total,
    String subtitle = '',
  }) => wishing(() => _api.reportProgress(leaseId, done, total, subtitle));

  @override
  Future<void> releaseLease(String leaseId) =>
      wishing(() => _api.releaseLease(leaseId));

  @override
  Future<void> scheduleWake(DateTime? at) =>
      wishing(() => _api.scheduleWake(at?.millisecondsSinceEpoch));

  @override
  Future<void> startService(NativeServiceNotice notice) =>
      calling(() => _api.startService(notice));

  @override
  Future<void> updateService(NativeServiceNotice notice) =>
      wishing(() => _api.updateService(notice));

  @override
  Future<void> stopService() => wishing(_api.stopService);

  @override
  Future<bool> isServiceRunning() =>
      calling(_api.isServiceRunning, absent: () => false);

  @override
  Future<bool> wasServiceStoppedByUser() =>
      calling(_api.wasServiceStoppedByUser, absent: () => false);

  @override
  Future<void> setServiceTriggers(NativeServiceTriggers triggers) =>
      wishing(() => _api.setServiceTriggers(triggers));

  @override
  Future<void> setServiceUpkeep(NativeServiceUpkeep upkeep) =>
      wishing(() => _api.setServiceUpkeep(upkeep));

  @override
  Future<void> setSoundUse(NativeSoundUse use) =>
      wishing(() => _api.setSoundUse(use));

  @override
  Future<NativeServiceRun?> serviceRun() =>
      calling(_api.serviceRun, absent: () => null);

  @override
  Future<NativeBackgroundLimits> backgroundLimits() =>
      calling(_api.backgroundLimits);

  @override
  Future<void> askForBatteryExemption() => calling(_api.askForBatteryExemption);

  @override
  Future<NativeExit?> lastExit() => calling(_api.lastExit, absent: () => null);

  @override
  Future<void> openSettings(NativeSettingsPage page) =>
      calling(() => _api.openSettings(page));

  @override
  Future<bool> hasClipboardFiles() =>
      calling(_api.hasClipboardFiles, absent: () => false);

  @override
  Future<List<NativeFile>> clipboardFiles(String directory) =>
      calling(() => _api.clipboardFiles(directory));

  @override
  Future<void> copyText(String text, {bool isSecret = false}) =>
      calling(() => _api.copyText(text, isSecret));

  @override
  Future<void> setKeepAwake(bool on) => wishing(() => _api.setKeepAwake(on));

  @override
  Future<void> setScreenDimmed(bool on) =>
      wishing(() => _api.setScreenDimmed(on));

  @override
  Future<void> setPrivateScreen(bool on) =>
      wishing(() => _api.setPrivateScreen(on));

  @override
  Future<void> setShortcuts(List<NativeShortcut> shortcuts) =>
      wishing(() => _api.setShortcuts(shortcuts));

  @override
  Future<void> updateWidget(NativeWidgetState state) =>
      wishing(() => _api.updateWidget(state));

  @override
  Future<void> setDirectory(
    List<NativeAgentEntry> agents,
    List<NativeRoutineEntry> routines,
  ) => wishing(() => _api.setDirectory(agents, routines));

  @override
  Future<void> answerRequest(
    String id,
    NativeRequestOutcome outcome,
    String text,
  ) => wishing(() => _api.answerRequest(id, outcome, text));

  @override
  Future<void> startDiscovery(String type) =>
      wishing(() => _api.startDiscovery(type));

  @override
  Future<void> stopDiscovery(String type) =>
      wishing(() => _api.stopDiscovery(type));

  @override
  Future<void> announce({
    required String type,
    required String name,
    required int port,
    Map<String, String> txt = const {},
  }) => calling(() => _api.announce(type, name, port, txt));

  @override
  Future<void> stopAnnouncing() => wishing(_api.stopAnnouncing);
}
