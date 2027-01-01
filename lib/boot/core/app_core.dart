import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart'
    show
        AgentChats,
        HostStatusTool,
        LendableShell,
        LendingStore,
        PdfTool,
        PhoneAbility,
        PhoneLoans,
        PhoneTools,
        ScreenTool,
        WebAddresses,
        browserTools,
        deviceTools;
import 'package:fc_runtime/fc_runtime.dart' show GoogleSignIn, ShellOwner;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer;
import 'package:logging/logging.dart';

import '../../app/look/abilities.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/needs_you.dart';
import '../../app/services/app_lock.dart';
import '../../app/services/app_services.dart';
import '../../app/services/lending_desk.dart';
import '../../app/services/log_book.dart';
import '../../app/state/preferences.dart';
import '../../app/state/screen_waking.dart';
import '../../device/error_kind.dart';
import '../../device/speech/speech_synthesis.dart';
import '../../device/speech/voice_engine.dart';
import '../../device/web/picture_store.dart';
import '../../device/web/sign_in_sheet.dart';
import '../../features/settings/voice_preferences.dart';
import '../../host/notices/agent_faces.dart';
import '../../host/notices/notice_center.dart' show AppNews, NoticeCenter;
import '../../host/permission_wishes.dart';
import '../../host/phone_host.dart';
import '../../host/server/host_report.dart';
import '../../host/server/phone_server_watch.dart';
import '../../host/shell/awake_shell.dart';
import '../../local/node/mail.dart' show GoogleSetup;
import '../../local/node/node_media.dart';
import '../../local/node/node_phone.dart';
import '../errors/start_guard.dart';
import '../launch/kept_share.dart';
import '../network/nearby.dart';
import 'app_works.dart';
import 'deleted_agents.dart';
import 'fresh_agents.dart';
import 'kept_hues.dart';
import 'late_loans.dart';
import 'lending_rounds.dart';
import 'own_machine.dart';
import 'phone_parts.dart';
import 'phone_start.dart';
import 'surroundings.dart';

final Logger _logger = Logger('app.start');

/// Everything the app consists of, without its window. There is one for as long
/// as the process lives, whether anybody looks at it or not.
final class AppCore {
  AppCore._(
    this._around, {
    required this.preferences,
    required this.navigator,
    required this.lock,
    required this._log,
    required this._guard,
  });

  /// Puts the parts together, in the order in which they need each other. The
  /// agents of this phone start behind it. When something fails, everything is
  /// closed again.
  static Future<AppCore> open(
    Surroundings around, {
    required Preferences preferences,
    required AppNavigator navigator,
    required AppLock lock,
    required LogBook log,
    required StartGuard guard,
  }) async {
    final core = AppCore._(
      around,
      preferences: preferences,
      navigator: navigator,
      lock: lock,
      log: log,
      guard: guard,
    );
    try {
      await core._open();
      return core;
    } on Object {
      await core.close();
      rethrow;
    }
  }

  final Surroundings _around;
  final Preferences preferences;
  final AppNavigator navigator;
  final AppLock lock;
  final LogBook _log;
  final StartGuard _guard;

  /// "Show what agents say", also on a locked phone.
  late final Preference<bool> showsContent = preferences.flag(
    NoticeCenter.contentSetting,
    or: true,
  );
  late final AgentFaces faces = AgentFaces(preferences);
  late final PhoneParts parts;
  late final PhoneHost host;
  late final PermissionWishes wishes;
  late final NodePhone phone;
  late final LocalFleet fleet;
  late final AppServices services;
  late final PhoneServerWatch _server;

  /// Servers in the local network, for the pages.
  late final Nearby nearby = Nearby(
    _around.native.system,
    isOwn: (peer) =>
        host.system.value?.localAddresses.contains(peer.host) ?? false,
  );
  late final ProviderContainer container;
  late final Live<List<Need>> needs;
  late final AppWorks works;
  late final PictureStore _pictures = PictureStore(_around.paths.webPictures);
  late final KeptShare shared = KeptShare(_around.paths.shared);

  late final LendingStore _store;
  late final DeletedAgents _deleted;
  late final KeptHues _hues;

  /// Completes when this phone can be lent, or cannot be.
  late final Future<void> lending;

  /// What machines have to wait for before they connect. The calendars can take
  /// seconds to read, and nobody waits for them who does not borrow the phone.
  Future<void> get beforeMachines => _isLent ? lending : Future.value();

  bool get _isLent => _store.book.machines.any(_store.book.isLent);
  final LateLoans _loans = LateLoans();
  PhoneLoans? _lent;

  /// What has to be closed, the last one first.
  final List<Future<void> Function()> _closers = [];
  bool _isClosed = false;

  Future<void> _open() async {
    await _timed('phone', _openPhone);
    await _timed('host', _openHost);
    await _timed('machines', () async {
      _makePhone();
      _openMachines();
    });
    final lends = _startLending();
    lending = _isLent
        ? lends.timeout(
            const Duration(seconds: 3),
            onTimeout: () => _logger.warning('Lending takes its time'),
          )
        : lends;
    _connect();
    unawaited(_timed('agents work', phone.restart).whenComplete(parts.settle));
  }

  static Future<T> _timed<T>(String part, Future<T> Function() open) async {
    final watch = Stopwatch()..start();
    try {
      return await open();
    } finally {
      _logger.info('$part: ${watch.elapsedMilliseconds} ms');
    }
  }

  Future<void> _openPhone() async {
    parts = await _around.makePhone(
      PhoneSetting(
        preferences: preferences,
        // Agents show nothing behind a closed door.
        navigator: () => lock.isOpen ? navigator.state : null,
        isLocked: () => !lock.isOpen,
        showsContent: () => showsContent.value,
        agentOf: _agentCalled,
        words: () => host.words,
        mayWakeScreen: () => ScreenWaking.isOn(phone, preferences),
        explainScreen: () =>
            navigator.cover(const SettingsCover([OtherAppsSpot()])),
      ),
    );
    _closers.add(parts.close);
  }

  NoticeAgent? _agentCalled(String name) {
    for (final machine in fleet.machines.value) {
      for (final agent in machine.agents.all.value) {
        if (agent.name != name) continue;
        return faces.of(machine.id, agent.id, name: name).agent;
      }
    }
    return null;
  }

  Future<void> _openHost() async {
    // Everything that opens a page follows the same rules.
    final addresses = WebAddresses(
      allowedHosts: () =>
          WebAddresses.hostsOf(phone.settings['web.local_hosts']),
      clock: _around.clock,
    );
    final tools = PhoneTools(
      parts.phone,
      tools: [
        ...deviceTools(addresses: addresses),
        ...browserTools(addresses: addresses),
        ScreenTool(agentChats: AgentChats(_namesInMessengers)),
        const PdfTool(),
        HostStatusTool(
          () => makeHostReport(
            phone: phone,
            outside: parts.outside,
            server: _server,
            notices: host.notices,
            isAndroid: _around.isAndroid,
          ),
        ),
      ],
      clock: _around.clock,
      // The temporary files of the phone do not last as long as a chat.
      media: () => switch (phone.node.value) {
        final node? => NodeMedia(node),
        null => null,
      },
      agentName: (id) => faces.of(phoneMachineId, id).name,
      phrases: () => host.phrases,
      onWanted: (ability) => wishes.add(ability),
    );
    host = await PhoneHost.create(
      native: _around.native,
      tools: tools,
      closeTools: tools.close,
      preferences: preferences,
      isAndroid: _around.isAndroid,
      openModels: _around.paths.openModels,
      secrets: _around.secrets,
      spokenLanguage: () => VoicePreferences(preferences).language.value,
      ownTranscriber: parts.transcribe,
      speechSynthesis: PhoneSpeechSynthesis(
        _around.native.speechFile,
        choice: () {
          final voice = VoicePreferences(preferences);
          return VoiceChoice(
            language:
                voice.language.value ??
                PlatformDispatcher.instance.locale.toLanguageTag(),
            voiceId: voice.voiceId.value,
            speed: voice.speed,
          );
        },
      ),
      now: _around.now,
    );
    _closers.add(host.close);
    wishes = PermissionWishes(
      phone: parts.phone,
      preferences: preferences,
      status: host.system,
      tell: (ability) {
        final words = host.words;
        host.notifier.tell(
          AppNews.permission,
          title: words.noticePermission,
          text: words.noticePermissionText(words.ability(ability)),
        );
      },
      takeBack: () => host.notifier.takeBack(AppNews.permission),
    );
    _closers.add(wishes.close);
  }

  /// Under what the messengers of the user show the agents of this phone. A bot
  /// has a name of its own there, which is mostly that of its agent.
  Iterable<String> _namesInMessengers() => [
    for (final channel in phone.channels.all.value) ?channel.accountName,
    for (final agent in phone.agents.all.value) agent.name,
  ];

  void _makePhone() {
    final version = parts.phone.facts.appVersion;
    final start = PhoneStarter(
      around: _around,
      host: host,
      version: version,
      guard: _guard,
      forgetRest: _forgetEverything,
      takeSignIns: parts.settle,
    );
    phone = NodePhone(
      start: start.call,
      replacing: start.replacing,
      version: version,
      leases: host.leases,
      browse: (page) => lock.signIn(() => parts.outside.browse(page)),
      closeBrowser: () => parts.outside.closeBrowser(),
      isOnline: () => host.system.value?.isOnline ?? true,
      readLinuxBytes: start.readLinuxBytes,
      clock: _around.clock,
      places: host.places,
      google: _googleSetup(),
    );
    _closers.add(phone.close);
  }

  /// Signing in with Google needs a client id of whoever builds the app, see
  /// docs/release.md. So far there is one for iPhone and iPad only.
  GoogleSetup? _googleSetup() {
    const id = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');
    return Platform.isIOS && GoogleSignIn.isClientId(id)
        ? (
            clientId: id,
            show: (page, scheme) =>
                lock.signIn(() => showSignInSheet(page, scheme)),
          )
        : null;
  }

  void _openMachines() {
    final facts = parts.phone.facts;
    _store = LendingStore.open(_around.paths.lending, clock: _around.clock);
    _closers.add(() async => _store.close());
    final line = OwnMachineLine(phone.node);
    fleet = LocalFleet(
      paths: _around.paths.client,
      factories: {
        MachineKind.phone: (record, context) => HermesMachine.phone(
          record,
          context,
          dial: line.dial,
          requester: line,
        ),
        MachineKind.hermes: HermesMachine.remote,
        MachineKind.openClaw: openClawMachine,
      },
      keyStore: _around.secrets,
      deviceName: facts.name,
      appVersion: facts.appVersion,
      isAndroid: _around.isAndroid,
      loans: _loans,
      ownPorts: () => {
        for (final port in phone.connections.status.value.ports)
          if (port.isListening) port.port,
      },
      clock: _around.clock,
    );
    _closers
      ..add(_loans.close)
      ..add(fleet.close);
    faces.attach(fleet, phone.agents.all);
    _closers.add(FreshAgents(fleet, phone.agents).close);
    _closers.add(() async => nearby.close());
    _server = PhoneServerWatch(
      isServed: host.isServed,
      system: host.system,
      channels: phone.channels.all,
      pulses: host.pulses,
      start: host.startService,
      now: _around.now,
    );
    _closers.add(_server.close);
    services = AppServices(
      facts: AppFacts(
        version: facts.appVersion,
        build: facts.appBuild,
        isAndroid: _around.isAndroid,
        deviceName: facts.name,
        systemVersion: facts.systemVersion,
        canControlScreen: parts.phone.abilities.contains(PhoneAbility.screen),
        hasOldLinux: !_around.isAndroid || _around.paths.oldLinux.existsSync(),
      ),
      preferences: preferences,
      lock: lock,
      fleet: fleet,
      nearby: nearby,
      thisPhone: phone,
      phone: parts.phone,
      lending: LendingDesk(book: _store.book, history: _store.history),
      notices: host.notices,
      linux: host.linux,
      builtIn: host.builtIn,
      openModels: host.openModels,
      speech: parts.speech,
      ownRecognition: parts.ownRecognition,
      line: parts.line,
      recordings: parts.recordings,
      webPictures: _pictures,
      outside: parts.outside,
      server: _server,
      log: _log,
      now: _around.now,
    );
    // Behind the door nothing says what is in a chat.
    final door = lock.state.changes.listen((state) {
      if (state.door != Door.open) unawaited(parts.recordings.stop());
    });
    _closers.add(door.cancel);
    container = ProviderContainer(overrides: services.overrides);
    _closers.add(() async => container.dispose());
    needs = container.read(needsProvider);
  }

  void _connect() {
    host.attach(
      fleet: fleet,
      phoneAgents: phone.agents.all,
      needs: needs,
      lending: services.lending,
    );
    _hues = KeptHues(phone.agents, preferences)..start();
    _closers.add(_hues.close);
    _deleted = DeletedAgents(
      phone,
      forget: {
        'color': (id) async => _hues.forget(id),
        if (host.shell case final shell?)
          'linux': (id) => shell.forget(ShellOwner.agent(id)),
      },
      holdsWork: const {'linux'},
      notes: preferences.text(DeletedAgents.setting),
    )..start();
    _closers.add(_deleted.close);
    works = AppWorks(this, _around, _guard)..start();
    _closers.add(works.close);
  }

  /// The user deletes everything, or the last process did not get to the end of
  /// it. The other machines are gone already.
  Future<void> _forgetEverything() async {
    final steps = <String, Future<void> Function()>{
      'agents': _deleted.forgetAll,
      if (parts.phone.webViews case final webViews?)
        'sign-ins': webViews.forget,
      'chats': fleet.forgetPhone,
      'lending': _store.history.clear,
      'notifications': () async => host.notifier.clear(),
      'reminders': _cancelReminders,
      'temporary files': parts.files.clear,
      'borrowed files': _deleteBorrowed,
      'shared files': shared.clear,
      'pictures from the web': _pictures.clear,
      'speech model': parts.ownRecognition.turnOff,
      'open models': host.openModels.deleteAll,
    };
    for (final MapEntry(key: name, value: forget) in steps.entries) {
      try {
        await forget();
      } on Object catch (error, stack) {
        // The rest still has to go.
        _logger.severe('Not deleted: $name, ${kindOf(error)}', null, stack);
      }
    }
    // Last, so that whoever comes back in the middle of it begins with Welcome.
    preferences.reset();
    await preferences.flush();
  }

  Future<void> _cancelReminders() async {
    final planned = parts.phone.plannedNotices;
    for (final reminder in await planned.all()) {
      await planned.cancel(reminder.id);
    }
  }

  Future<void> _deleteBorrowed() async {
    final directory = Directory(_around.paths.borrowed);
    if (!directory.existsSync()) return;
    await for (final entry in directory.list(followLinks: false)) {
      await entry.delete(recursive: true);
    }
  }

  /// Reads the calendars first, which nobody has to wait for.
  Future<void> _startLending() async {
    try {
      await _lend();
    } on Exception catch (error, stack) {
      _logger.warning('Nothing is lent: ${kindOf(error)}', null, stack);
    }
  }

  Future<void> _lend() async {
    final shell = host.shell;
    final directory = Directory(_around.paths.borrowed);
    if (shell != null) await directory.create(recursive: true);
    final loans = await PhoneLoans.start(
      phone: parts.phone,
      store: _store,
      ask: services.lending.ask,
      nameOf: (borrower) => nameOfBorrower(borrower, faces, host.words),
      isOwn: (machineId) => machineId == phoneMachineId,
      shell: shell == null
          ? null
          : LendableShell(
              executor: AwakeShell(shell, host.leases),
              forget: shell.forget,
              directory: await directory.resolveSymbolicLinks(),
              systemName: 'Alpine Linux',
            ),
      clock: _around.clock,
      phrases: () => host.phrases,
    );
    if (_isClosed) return loans.close();
    _lent = loans;
    loans.forgetOthers(fleet.knows);
    final rounds = LendingRounds(loans, fleet)..start();
    _closers.addAll([loans.close, rounds.close]);
    _loans.use(
      loans,
      lentTo: [
        for (final machine in fleet.machines.value)
          if (_store.book.isLent(machine.id)) machine.id,
      ],
    );
  }

  /// The phone may have changed in ways that do not tell, such as the calendars.
  void lookAgain() => unawaited(_lent?.refresh());

  /// In the order in which nothing is missed: whoever uses another part is
  /// closed before it.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    for (final close in _closers.reversed.toList()) {
      try {
        await close();
      } on Object catch (error, stack) {
        // The others still have to be closed.
        _logger.warning('Not closed: ${kindOf(error)}', null, stack);
      }
    }
    await preferences.flush();
  }
}
