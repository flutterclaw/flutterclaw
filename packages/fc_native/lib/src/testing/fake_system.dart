import '../api/native_exception.dart';
import '../api/native_system.dart';
import '../system.g.dart';
import 'fake_events.dart';

final class FakeSystem implements NativeSystem {
  final _events = FakeEvents<SystemEvent>();

  NativeInfo phone = NativeInfo(
    osVersion: '16',
    apiLevel: 36,
    manufacturer: 'Google',
    model: 'Pixel 9',
    deviceName: 'Pixel 9',
    isTablet: false,
    appVersion: '2.0.0',
    buildNumber: '1',
    packageName: 'ai.flutterclaw.flutterclaw',
    flavor: 'full',
    hasSandbox: true,
    hasScreenControl: true,
    hasLiveRuns: true,
  );

  NativeStatus state = NativeStatus(
    batteryPercent: 80,
    isCharging: false,
    isLowPowerMode: false,
    thermal: NativeThermal.nominal,
    transport: NativeTransport.wifi,
    isOnline: true,
    isProven: true,
    isMetered: false,
    isConstrained: false,
    hasVpn: false,
    localAddresses: const ['192.168.1.20'],
    timeZone: 'Europe/Madrid',
    locale: 'en-US',
    isForeground: true,
  );

  NativeBackgroundLimits limits = NativeBackgroundLimits(
    isExemptFromBatteryOptimization: true,
    isBackgroundRestricted: false,
    standbyBucket: 'active',
    isBackgroundRefreshOn: true,
  );

  /// Given to the next [takeLaunch].
  NativeLaunch? launch;
  bool isUiAttached = true;
  NativeExit? exit;

  /// What was asked for and is still in force.
  final Map<String, NativeLease> leases = {};
  final Set<String> discovered = {};
  final Map<String, (NativeRequestOutcome, String)> answers = {};
  final List<NativeSettingsPage> openedSettings = [];
  DateTime? wake;
  NativeServiceNotice? service;
  NativeServiceTriggers? triggers;
  NativeServiceUpkeep? upkeep;
  NativeSoundUse soundUse = NativeSoundUse.none;

  /// Told while [service] runs.
  NativeServiceRun? run;

  /// How often the user was asked about the battery.
  int exemptionQuestions = 0;
  NativeWidgetState? widget;
  List<NativeShortcut> shortcuts = const [];
  List<NativeAgentEntry> agents = const [];
  List<NativeRoutineEntry> routines = const [];
  ({String type, String name, int port, Map<String, String> txt})? announcement;
  bool isKeptAwake = false;
  bool isDimmed = false;
  bool isPrivate = false;

  void emit(SystemEvent event) => _events.add(event);

  /// Changes the state of the phone and tells about it.
  void change(NativeStatus next) {
    state = next;
    emit(StatusChanged(status: next));
  }

  /// The system takes a lease back.
  void expire(String leaseId) {
    leases.remove(leaseId);
    emit(LeaseExpired(leaseId: leaseId));
  }

  /// The user stops the service in its notification.
  void stopServiceAs(NativeServiceStop by) {
    service = null;
    emit(ServiceStopped(by: by));
  }

  @override
  Stream<SystemEvent> get events => _events.stream;

  /// What the app store says about the account, see [NativeSystem.storeCountry].
  String? store;

  @override
  Future<NativeInfo> info() async => phone;

  @override
  Future<String?> storeCountry() async => store;

  @override
  Future<NativeStatus> status() async => state;

  @override
  Future<NativeResources> resources() async => NativeResources(
    totalMemory: 8 << 30,
    availableMemory: 4 << 30,
    totalStorage: 128 << 30,
    freeStorage: 64 << 30,
    uptimeSeconds: 3600,
    isMemoryLow: false,
    isDozing: false,
  );

  @override
  Future<bool> hasUi() async => isUiAttached;

  @override
  Future<NativeLaunch?> takeLaunch() async {
    final taken = launch;
    launch = null;
    return taken;
  }

  @override
  Future<void> acquireLease(NativeLease lease) async =>
      leases[lease.id] = lease;

  @override
  Future<void> reportProgress(
    String leaseId, {
    required int done,
    required int total,
    String subtitle = '',
  }) async {}

  @override
  Future<void> releaseLease(String leaseId) async => leases.remove(leaseId);

  @override
  Future<void> scheduleWake(DateTime? at) async => wake = at;

  /// Android does not let the service start now.
  bool isServiceRefused = false;

  @override
  Future<void> startService(NativeServiceNotice notice) async {
    if (isServiceRefused) {
      throw const NativeException(NativeErrorCode.background, 'Not now');
    }
    service = notice;
  }

  @override
  Future<void> updateService(NativeServiceNotice notice) async {
    if (service != null) service = notice;
  }

  @override
  Future<void> stopService() async => service = null;

  @override
  Future<bool> isServiceRunning() async => service != null;

  /// In an earlier process.
  bool wasStoppedByUser = false;

  @override
  Future<bool> wasServiceStoppedByUser() async =>
      wasStoppedByUser && service == null;

  @override
  Future<void> setServiceTriggers(NativeServiceTriggers triggers) async =>
      this.triggers = triggers;

  @override
  Future<void> setServiceUpkeep(NativeServiceUpkeep upkeep) async =>
      this.upkeep = upkeep;

  @override
  Future<void> setSoundUse(NativeSoundUse use) async => soundUse = use;

  @override
  Future<NativeServiceRun?> serviceRun() async => service == null ? null : run;

  @override
  Future<void> askForBatteryExemption() async => exemptionQuestions++;

  @override
  Future<NativeBackgroundLimits> backgroundLimits() async => limits;

  @override
  Future<NativeExit?> lastExit() async => exit;

  @override
  Future<void> openSettings(NativeSettingsPage page) async =>
      openedSettings.add(page);

  /// Pictures and files that the user has copied.
  List<NativeFile> clipboard = const [];

  @override
  Future<bool> hasClipboardFiles() async => clipboard.isNotEmpty;

  @override
  Future<List<NativeFile>> clipboardFiles(String directory) async => clipboard;

  /// What was copied last.
  ({String text, bool isSecret})? copied;

  @override
  Future<void> copyText(String text, {bool isSecret = false}) async =>
      copied = (text: text, isSecret: isSecret);

  @override
  Future<void> setKeepAwake(bool on) async => isKeptAwake = on;

  @override
  Future<void> setScreenDimmed(bool on) async => isDimmed = on;

  @override
  Future<void> setPrivateScreen(bool on) async => isPrivate = on;

  @override
  Future<void> setShortcuts(List<NativeShortcut> shortcuts) async =>
      this.shortcuts = shortcuts;

  @override
  Future<void> updateWidget(NativeWidgetState state) async => widget = state;

  @override
  Future<void> setDirectory(
    List<NativeAgentEntry> agents,
    List<NativeRoutineEntry> routines,
  ) async {
    this.agents = agents;
    this.routines = routines;
  }

  @override
  Future<void> answerRequest(
    String id,
    NativeRequestOutcome outcome,
    String text,
  ) async => answers[id] = (outcome, text);

  @override
  Future<void> startDiscovery(String type) async => discovered.add(type);

  @override
  Future<void> stopDiscovery(String type) async => discovered.remove(type);

  @override
  Future<void> announce({
    required String type,
    required String name,
    required int port,
    Map<String, String> txt = const {},
  }) async => announcement = (type: type, name: name, port: port, txt: txt);

  @override
  Future<void> stopAnnouncing() async => announcement = null;
}
