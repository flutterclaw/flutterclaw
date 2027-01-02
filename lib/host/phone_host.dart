import 'dart:async';
import 'dart:io' show Directory;
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_client/fc_client.dart'
    show Fleet, Live, LiveValue, phoneMachineId;
import 'package:fc_core/fc_core.dart' show CancelToken, Phrases, randomHex;
import 'package:fc_llm/fc_llm.dart' show PhoneModel;
import 'package:fc_native/fc_native.dart'
    show
        LeaseExpired,
        Native,
        NativeException,
        NativeInfo,
        NativeServiceNotice,
        NativeServiceUpkeep,
        NativeStatus,
        NativeWakeReason,
        ServiceStopped,
        StatusChanged,
        SystemEvent,
        Woken;
import 'package:fc_runtime/fc_runtime.dart'
    show
        DeviceStatus,
        HostServices,
        HostToolProvider,
        SpeechSynthesis,
        WorkKind;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../app/navigation/place.dart';
import '../app/needs_you.dart';
import '../app/services/lending_desk.dart';
import '../app/services/linux_home.dart';
import '../app/services/notices.dart';
import '../app/services/own_recognition.dart' show OwnTranscriber;
import '../app/state/preferences.dart';
import '../local/this_phone.dart' show AgentProfile;
import '../words/words.dart';
import 'built_in/models_on_phone.dart';
import 'built_in/phone_built_in.dart';
import 'kept_events.dart';
import 'last_touch.dart';
import 'notices/notice_center.dart';
import 'open_models/open_model_store.dart';
import 'open_models/phone_open_models.dart';
import 'phone_phrases.dart';
import 'places/phone_places.dart';
import 'secrets/phone_secrets.dart';
import 'secrets/secret_vault.dart';
import 'shell/phone_linux.dart';
import 'shell/phone_shell.dart';
import 'shell/sandbox_watch.dart';
import 'status/phone_status.dart';
import 'work/lease_pool.dart';
import 'work/reachable.dart';
import 'work/standby.dart';
import 'work/wake_bell.dart';

export 'work/reachable.dart' show Availability;

final Logger _log = Logger('host');

/// The phone, as the agent sees it. Lives in the isolate of the screens, where
/// the plugins are, and is reached from the isolate of the agent.
final class PhoneHost implements HostServices {
  PhoneHost._(
    this._native, {
    required this.secrets,
    required this.tools,
    required this._closeTools,
    required this._preferences,
    required this._phrases,
    required this.builtIn,
    required this.openModels,
    required this._isAndroid,
    required this._spokenLanguage,
    required this._ownTranscriber,
    required this.speechSynthesis,
    required this._now,
    required bool hasSandbox,
    required NativeInfo? info,
    required NativeStatus? status,
  }) {
    _status = PhoneStatus(
      platform: _isAndroid ? 'android' : 'ios',
      info: info,
      now: status,
    );
    _touch = LastTouch(_now);
    leases = LeasePool(
      _native.system,
      costsNothing: () =>
          _status.value.isForeground || (_status.value.isCharging ?? false),
      wasJustTouched: () =>
          !_isAndroid && _status.value.isForeground && _touch.isRecent,
      title: () => words.noticeServiceWorking,
    );
    wakes = WakeBell(_native.system, hold: leases.hold);
    places = PhonePlaces(_native.places, hold: leases.hold);
    _service = ReachableService(
      _native.system,
      isAndroid: _isAndroid,
      notice: _serviceNotice,
      isForeground: () => _status.value.isForeground,
      isCharging: () => _status.value.isCharging ?? false,
      isBusy: () => leases.isBusy,
      stopWork: leases.expireAll,
      hasRefused: _preferences.flag('service.toldRefused', or: false),
      onRunning: ({required isRunning}) {
        _isServed.value = isRunning;
        if (isRunning) notifier.takeBack(AppNews.unreachable);
      },
      onRefused: () => notifier.tell(
        AppNews.unreachable,
        title: words.noticeUnreachable,
        text: _isAndroid
            ? words.noticeUnreachableText
            : words.noticeUnreachableApple,
      ),
    );
    if (status != null) _system.value = status;
    notifier = NoticeCenter(
      _native.notices,
      screen: _isAndroid ? _native.screen : null,
      pill: _isAndroid ? _native.pill : null,
      isAndroid: _isAndroid,
      preferences: _preferences,
      words: () => words,
      now: _now,
      phoneId: phoneMachineId,
      run: randomHex(4),
      isForeground: () => _status.value.isForeground,
      hold: leases.hold,
      openSettings: _native.system.openSettings,
      onStep: (step) => leases.report(
        done: step.done ?? 0,
        total: step.total ?? 0,
        step: step.step,
      ),
    );
    leases.onBusyChanged = () {
      _service.busyChanged();
      notifier.busyChanged(isBusy: leases.isBusy);
      _isBusy.value = leases.isBusy;
    };
    if (hasSandbox) {
      final sandbox = _sandbox = SandboxWatch(_native.sandbox);
      final linux = this.linux = PhoneLinux(
        sandbox,
        hold: () => leases.start(WorkKind.transfer),
        isOnline: () => _status.value.isOnline,
        untilForeground: _untilForeground,
      );
      final shell = this.shell = PhoneShell(sandbox, linux: linux);
      var known = (shell.isReady, shell.setup);
      // The agent looks again whether it can run commands, or set that up.
      void review() {
        final now = (shell.isReady, shell.setup);
        if (now == known) return;
        known = now;
        _status.announce();
      }

      _listening
        ..add(sandbox.news.listen((_) => review()))
        ..add(linux.state.changes.listen((_) => review()));
    } else {
      shell = null;
      linux = NoLinux();
    }
    _phrases.onChanged = _status.announce;
    builtIn
      ..onChanged = _status.announce
      ..isOnline = () => _status.value.isOnline;
    openModels
      ..onChanged = _status.announce
      ..hold = (() => leases.start(WorkKind.transfer))
      ..onProgress = ((done, total) => leases.report(done: done, total: total));
    _listening.add(_preferences.language.changes.listen((_) => _reword()));
  }

  /// Completes in a moment even when the phone does not answer: nothing else can
  /// start before it. [tools] belong to the host from here on, and [closeTools]
  /// is called when it closes.
  static Future<PhoneHost> create({
    required Native native,
    required HostToolProvider tools,
    required Preferences preferences,
    required bool isAndroid,
    PhoneSecrets? secrets,
    Future<void> Function()? closeTools,
    String? Function()? spokenLanguage,
    OwnTranscriber? ownTranscriber,
    SpeechSynthesis? speechSynthesis,
    Directory? openModels,
    DateTime Function() now = DateTime.now,
    Duration patience = const Duration(seconds: 2),
  }) async {
    final info = native.system.info();
    final status = native.system.status();
    final phrases = PhonePhrases(
      locale: () => _wordsFor(preferences).localeName,
    );
    final builtIn = PhoneBuiltIn(native.builtIn, isAndroid: isAndroid);
    final open = PhoneOpenModels(
      native.builtIn,
      store: OpenModelStore(
        openModels ?? Directory(p.join(Directory.systemTemp.path, 'models')),
      ),
      freeSpace: () async {
        try {
          return (await native.system.resources()).freeStorage;
        } on NativeException {
          return null;
        }
      },
      isAndroid: isAndroid,
    );
    final (known, current, _, _, _) = await (
      _within(info, patience),
      _within(status, patience),
      _within(phrases.review(), patience),
      _within(builtIn.review(), patience),
      _within(open.look(), patience),
    ).wait;
    final host = PhoneHost._(
      native,
      secrets: secrets ?? PhoneSecrets(const PluginVault()),
      tools: tools,
      closeTools: closeTools,
      preferences: preferences,
      spokenLanguage: spokenLanguage,
      ownTranscriber: ownTranscriber,
      speechSynthesis: speechSynthesis,
      phrases: phrases,
      builtIn: builtIn,
      openModels: open,
      isAndroid: isAndroid,
      now: now,
      hasSandbox: known?.hasSandbox ?? isAndroid,
      info: known,
      status: current,
    );
    host._start(
      late: (known == null ? info : null, current == null ? status : null),
    );
    return host;
  }

  Future<void> _untilForeground() async {
    if (_status.value.isForeground) return;
    await _status.changes.firstWhere(
      (status) => status.isForeground,
      orElse: () => _status.value,
    );
  }

  static Future<T?> _within<T>(Future<T> call, Duration patience) async {
    try {
      return await call.timeout(patience);
    } on NativeException catch (error) {
      _log.warning('The phone does not tell: $error');
    } on TimeoutException {
      _log.warning('The phone takes its time');
    }
    return null;
  }

  final PhonePhrases _phrases;
  final Native _native;
  final Preferences _preferences;
  final bool _isAndroid;
  final DateTime Function() _now;

  /// The language the user speaks, if they have said so.
  final String? Function()? _spokenLanguage;

  /// Asked before the system.
  final OwnTranscriber? _ownTranscriber;

  @override
  final SpeechSynthesis? speechSynthesis;
  final Future<void> Function()? _closeTools;

  @override
  final PhoneSecrets secrets;

  @override
  final HostToolProvider tools;

  @override
  late final PhoneShell? shell;

  @override
  late final LeasePool leases;

  @override
  late final WakeBell wakes;

  @override
  late final NoticeCenter notifier;

  @override
  late final PhonePlaces places;

  /// The Linux environment, for its page.
  late final LinuxHome linux;

  /// The AI that the phone brings with it, for its pages.
  final PhoneBuiltIn builtIn;

  /// The ones the user can download, for their pages.
  final PhoneOpenModels openModels;

  @override
  late final PhoneModel phoneModel = ModelsOnPhone(builtIn, openModels);

  /// The permission to notify, for the settings and the first start.
  Notices get notices => notifier.permission;

  /// What the system last told about the phone. Null until it has.
  Live<NativeStatus?> get system => _system;
  final LiveValue<NativeStatus?> _system = LiveValue(null);

  /// Whether the foreground service of Android keeps the app from being frozen, or
  /// what an iPhone has in its place.
  Live<bool> get isServed => _isServed;
  final LiveValue<bool> _isServed = LiveValue(false);

  /// Whether an agent works, or something is being transferred.
  Live<bool> get isBusy => _isBusy;
  final LiveValue<bool> _isBusy = LiveValue(false);

  late final PhoneStatus _status;
  late final ReachableService _service;
  late final LastTouch _touch;
  SandboxWatch? _sandbox;
  final List<StreamSubscription<Object?>> _listening = [];
  final KeptEvents<SystemEvent> _others = KeptEvents();
  bool _hasNews = false;
  Future<void>? _closing;

  @override
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) return null;
    final own = await _ownTranscriber?.call(
      path,
      language: language,
      cancel: cancel,
    );
    if (cancel?.isCancelled ?? false) return null;
    if (own != null) {
      _preferences.hasMissedVoice.value = false;
      return own;
    }
    // The next recording waits until this one is done or given up.
    final stopListening = cancel?.onCancel((_) => unawaited(_giveUp(path)));
    String? said;
    try {
      // Unlike a company, the phone does not find out the language.
      said = await _native.hearing.transcribe(
        path,
        language: language ?? _spokenLanguage?.call(),
      );
    } on NativeException catch (error) {
      _log.info('The phone did not write down a recording: $error');
    } finally {
      stopListening?.call();
    }
    if (cancel?.isCancelled ?? false) return null;
    // The agent hears of it, but only the owner can do something about it.
    _preferences.hasMissedVoice.value = said == null;
    return said;
  }

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) return null;
    try {
      final copy = await _native.device.copyPicture(path, maxSize: maxSide);
      return cancel?.isCancelled ?? false ? null : copy;
    } on NativeException catch (error) {
      _log.info('The phone made no copy of a picture: $error');
      return null;
    }
  }

  Future<void> _giveUp(String recording) async {
    try {
      await _native.hearing.cancel(recording);
    } on NativeException catch (error) {
      _log.info('The recognition could not be stopped: $error');
    }
  }

  @override
  Phrases get phrases => _phrases.value;

  @override
  DeviceStatus get status => _status.value;

  @override
  Stream<DeviceStatus> get statusChanges => _status.changes;

  /// What the system reports and nobody here needs: requests of Siri, places
  /// that were reached, machines that were found. Kept for the first listener.
  Stream<SystemEvent> get otherEvents => _others.stream;

  /// Where a tap on a notification leads. The last one waits for the first
  /// listener.
  Stream<Place> get opened => notifier.opened;

  /// When the agents of this phone can be reached. Set it as soon as the
  /// settings are read, and when they change.
  set availability(Availability? value) => _service.mode = value;

  /// Null until it was set.
  Availability? get availability => _service.mode;

  /// What keeps the connections alive while they can be reached.
  set upkeep(NativeServiceUpkeep value) => _service.upkeep = value;

  /// Starts the service again, after the user or Android has ended it.
  void startService() => _service.start();

  /// The agents do not work now. The service goes on, so that they can come
  /// back without the user.
  set isPaused(bool value) {
    if (value == _isPaused) return;
    _isPaused = value;
    _service.wordsChanged();
  }

  bool _isPaused = false;

  /// The system woke the phone for its agents.
  Stream<void> get woken => _woken.stream;
  final StreamController<void> _woken = StreamController.broadcast();

  /// The same, when it only was to look after the connections.
  Stream<void> get pulses => _pulses.stream;
  final StreamController<void> _pulses = StreamController.broadcast();

  /// Whether the user and an agent talk, with the microphone.
  set isTalking(bool value) => _service.isTalking = value;

  /// Whom the permanent notification of Android and the Live Activity of iOS show
  /// while the agents can be reached.
  set standby(Standby? value) {
    if (value == _standby) return;
    _standby = value;
    _service.wordsChanged();
  }

  Standby? _standby;

  void _start({required (Future<NativeInfo>?, Future<NativeStatus>?) late}) {
    _touch.start();
    final (info, status) = late;
    // Asks the app store, which may take its time.
    unawaited(_later(_native.system.storeCountry(), _status.takeStoreCountry));
    if (info != null) unawaited(_later(info, _status.takeInfo));
    if (status != null) {
      unawaited(
        _later(status, (status) {
          // What was reported in the meantime is newer.
          if (!_hasNews) _take(status);
        }),
      );
    }
    // This gives the events their first listener, who gets those from before.
    _listening.add(
      _native.system.events.listen(
        _hear,
        onError: (Object error) => _log.warning('No news: $error'),
      ),
    );
    _listening.add(
      places.access.changes.listen((access) => _status.placeAccess = access),
    );
    places.start();
    notifier.start();
    notifier.foregroundChanged();
    unawaited(
      _later(
        _findService(),
        (service) => _service.found(
          isRunning: service.isRunning,
          wasStoppedByUser: service.wasStopped,
        ),
      ),
    );
  }

  Future<({bool isRunning, bool wasStopped})> _findService() async => (
    isRunning: await _native.system.isServiceRunning(),
    wasStopped: await _native.system.wasServiceStoppedByUser(),
  );

  Future<void> _later<T>(Future<T> call, void Function(T value) take) async {
    try {
      final value = await call;
      if (_closing == null) take(value);
    } on NativeException catch (error) {
      _log.info('No late answer: ${error.code.name}');
    }
  }

  /// Connects the notifications with the app. Call it once, when the machines
  /// and the lists of the inbox exist.
  void attach({
    required Fleet fleet,
    required Live<List<AgentProfile>> phoneAgents,
    required Live<List<Need>> needs,
    required LendingDesk lending,
  }) => notifier.attach(
    fleet: fleet,
    phoneAgents: phoneAgents,
    needs: needs,
    lending: lending,
  );

  void _hear(SystemEvent event) {
    switch (event) {
      case StatusChanged(:final status):
        _hasNews = true;
        _take(status);
      case LeaseExpired(:final leaseId):
        leases.expired(leaseId);
      case Woken(:final reason):
        wakes.ring(reason);
        _service.woken();
        _woken.add(null);
        if (reason == NativeWakeReason.pulse) _pulses.add(null);
      case ServiceStopped(:final by):
        _service.stopped(by);
      default:
        _others.add(event);
    }
  }

  void _take(NativeStatus status) {
    final before = _status.value;
    _status.take(status);
    _system.value = status;
    final now = _status.value;
    if (now.isForeground != before.isForeground) {
      // The clock can be another one after a visit to the settings.
      unawaited(_phrases.review());
      if (now.isForeground) {
        unawaited(places.review());
        // The user may have turned it on in the settings.
        unawaited(builtIn.review());
        openModels.comeBack();
      }
      _service.foregroundChanged();
      notifier.foregroundChanged();
    } else if (now.isCharging != before.isCharging) {
      _service.chargingChanged();
    }
    if (now.locale != before.locale && before.locale != null) _reword();
  }

  void _reword() {
    unawaited(_phrases.review());
    _service.wordsChanged();
    notifier.wordsChanged();
  }

  /// Read each time: the language can change while the app runs.
  Words get words => _wordsFor(_preferences);

  static Words _wordsFor(Preferences preferences) => AppLanguages.words(
    AppLanguages.shown(
      preferences.language.value,
      PlatformDispatcher.instance.locales,
    ),
  );

  NativeServiceNotice _serviceNotice({
    required bool isWorking,
    required bool usesMicrophone,
  }) {
    final words = this.words;
    // Something goes on that the user may want to end.
    if (usesMicrophone || isWorking) {
      return NativeServiceNotice(
        title: usesMicrophone
            ? words.noticeServiceTalking
            : words.noticeServiceWorking,
        text: usesMicrophone
            ? words.noticeServiceTalkingText
            : words.noticeServiceWorkingText,
        stopLabel: words.chatStop,
        usesMicrophone: usesMicrophone,
      );
    }
    final standby = _standby;
    if (_isPaused) {
      return NativeServiceNotice(
        title: words.noticeServicePaused,
        text: words.noticeServicePausedText,
        usesMicrophone: false,
        orbColors: standby == null ? const [] : orbOfStandby(standby),
        tint: standby == null ? null : tintOfStandby(standby),
      );
    }
    return noticeOfStandby(
      standby,
      words,
      When(
        words,
        _now(),
        is24Hours: PlatformDispatcher.instance.alwaysUse24HourFormat,
      ),
    );
  }

  /// Call it after the agent was closed. What it still wants then fails.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _touch.stop();
    await [for (final subscription in _listening) subscription.cancel()].wait;
    wakes.close();
    places.close();
    builtIn.close();
    openModels.close();
    await _closeTools?.call();
    await notifier.close();
    if (linux case final PhoneLinux linux) await linux.close();
    await _sandbox?.close();
    leases.onBusyChanged = null;
    await leases.close();
    _service.close();
    _others.close();
    await _woken.close();
    await _pulses.close();
    _status.close();
    _system.close();
    _isServed.close();
    _isBusy.close();
  }
}
