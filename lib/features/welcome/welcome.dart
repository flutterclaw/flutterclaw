import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart' show PermissionState, PhoneAbility;
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/moved_in.dart';
import '../../app/parts/restore_backup.dart';
import '../../app/parts/winged_orb.dart';
import '../../app/parts/without_old.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/preferences.dart';
import '../../app/state/transfer_run.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../server/power_mode.dart';
import 'parts/account_sheet.dart';
import 'parts/choose_home.dart';
import 'parts/first_agent.dart';
import 'parts/meet_agent.dart';
import 'parts/moving.dart';
import 'parts/now_server.dart';
import 'parts/offer_apps.dart';
import 'parts/stage.dart';
import 'parts/step_look.dart';
import 'welcome_step.dart';

/// The first start.
class Welcome extends ConsumerStatefulWidget {
  const Welcome({super.key});

  @override
  ConsumerState<Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends ConsumerState<Welcome> with Acting {
  final _name = TextEditingController();
  AgentHue _hue = AgentHue.wing;
  Character _character = Character.calm;

  /// What the user has answered here. Null before they did.
  bool? _wantsPhone;

  /// Where the user has got to since their agent is there. Null before.
  WelcomeStep? _after;
  AgentProfile? _agent;

  /// The ids of what was there before the user went to add something.
  Set<String>? _machinesBefore;
  Set<String>? _accountsBefore;

  /// Was just connected. The first chat starts when its agents are known.
  Machine? _arrived;
  bool _hasWaited = false;
  Timer? _patience;
  bool _isSlow = false;

  final List<StreamSubscription<Object?>> _subscriptions = [];
  AppNavigator? _navigator;
  bool _isOver = false;

  /// What the page shows. The end of the first start changes what [stepOf] says,
  /// while this page is still seen on its way out.
  WelcomeStep? _step;

  /// A machine that has just been connected knows its agents within moments.
  /// After this the user goes on without a chat.
  static const Duration _untilAgents = Duration(seconds: 6);
  static const Duration _untilSlow = Duration(seconds: 3);

  Preferences get _preferences => ref.read(preferencesProvider);
  ThisPhone get _phone => ref.read(thisPhoneProvider);
  late final Transfers _transfers = ref.read(transfersProvider);
  Fleet get _fleet => ref.read(fleetProvider);

  List<ProviderView> get _accounts => [
    for (final account in _phone.accounts.all.value)
      if (account.isConfigured) account,
  ];

  Iterable<Machine> get _others =>
      _fleet.machines.value.where((m) => m.kind != MachineKind.phone);

  @override
  void initState() {
    super.initState();
    _subscriptions
      ..add(_fleet.machines.changes.listen((_) => _look()))
      ..add(_phone.accounts.all.changes.listen((_) => _look()))
      ..add(_phone.state.changes.listen((_) => _look()));
    _transfers.restore.addListener(_showRestore);
    _patience = Timer(_untilSlow, () => setState(() => _isSlow = true));
    // The app was closed after a machine was connected and before its first
    // chat.
    if (!_preferences.isWelcomed.value) _machinesBefore = const {};
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A name to accept or to change.
    if (_navigator == null) _name.text = context.words.welcomeDefaultName;
    final navigator = AppNavigator.of(context);
    if (navigator == _navigator) return;
    _navigator?.removeListener(_look);
    _navigator = navigator..addListener(_look);
  }

  @override
  void dispose() {
    _navigator?.removeListener(_look);
    _transfers.restore.removeListener(_showRestore);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _patience?.cancel();
    _name.dispose();
    super.dispose();
  }

  /// Goes on when what the user went to add is there. The page where they add it
  /// lies above this one, and closes when they are done with it.
  void _look() {
    if (!mounted || _isOver) return;
    _useNewAccount();
    if (_machinesBefore case final before?) {
      final added = _others.where((m) => !before.contains(m.id)).lastOrNull;
      if (added != null) {
        // From here on the app works, whatever comes next.
        _preferences.isWelcomed.value = true;
        if (_isInFront) _goOnWith(added);
      }
    }
    if (!_isInFront || _after != null || isBusy() || isBusy('backup')) return;
    if (_arrived case final machine?) {
      final agents = machine.agents.all.value;
      if (agents.isNotEmpty || _hasWaited) _finishSoon(() => usualOf(agents));
      return;
    }
    // The agent has a name already: from another day, or because the app was
    // closed before the end. Then the user goes on where they were.
    final wantsPhone = _wantsPhone ?? !_preferences.isWelcomed.value;
    if (wantsPhone && _accounts.isNotEmpty && _hasNamedAgent) {
      if (_phone.state.value case PhoneReady(movedIn: null)) {
        _preferences.isWelcomed.value
            ? _finishSoon(() => agentOnPhone(_fleet))
            : setState(() => _after = const NowServer());
      }
    }
  }

  void _showRestore() => setState(() {});

  /// [_look] may be called while the navigator tells its listeners. Whoever moved
  /// it may be about to open a chat, which must not be replaced.
  void _finishSoon(AgentSummary? Function() agent) => scheduleMicrotask(() {
    if (mounted && _isInFront) _finish(agent());
  });

  bool get _hasNamedAgent {
    final agents = _phone.agents.all.value;
    return agents.isNotEmpty && blankAgent(agents) == null;
  }

  bool get _isInFront => _navigator!.place.covers.lastOrNull is WelcomeCover;

  void _goOnWith(Machine machine) {
    if (_arrived != null) return;
    setState(() {
      _arrived = machine;
      _machinesBefore = null;
    });
    _subscriptions.add(machine.agents.all.changes.listen((_) => _look()));
    _patience?.cancel();
    _patience = Timer(_untilAgents, () {
      _hasWaited = true;
      _look();
    });
  }

  /// At once, so that the page that says "connected" already shows what will be
  /// used, and what the user chooses there stays.
  void _useNewAccount() {
    final before = _accountsBefore;
    if (before == null) return;
    final added = _accounts.where((a) => !before.contains(a.id)).firstOrNull;
    if (added == null) return;
    _accountsBefore = null;
    if (before.isNotEmpty) unawaited(_think(added));
  }

  /// The user added another account because they want it to be used.
  Future<void> _think(ProviderView account) =>
      act(key: 'account', () => useForNewAgent(_phone.accounts, account.id));

  /// The end of the first start: a chat with [agent], or the empty app.
  void _finish(AgentSummary? agent) {
    if (!mounted || _isOver) return;
    _isOver = true;
    // Whoever looks around first, or goes on with a backup, has not read that
    // the phone is a server. The chats say it once an account is there.
    if (_after != null) _preferences.knowsServer.value = true;
    _preferences.isWelcomed.value = true;
    if (agent == null) {
      AppNavigator.of(context).go(Destination.chats);
    } else {
      startChat(context, ref, agent: agent);
    }
  }

  /// The phone said that it is a server, and asked for what it needs.
  void _goOnFromServer() {
    if (_phone.settings[PowerMode.path] != PowerMode.off.setting) {
      // Whoever has just read about it is not asked once more at once.
      _preferences.askedToStayOn.value ??=
          '${ref.read(nowProvider)().millisecondsSinceEpoch}';
    }
    // The other apps of a phone are what an agent there is good for, and nobody
    // finds the switch for it alone. A messenger leads away from here, so it
    // comes after them.
    final canOffer =
        ref.read(factsProvider).canControlScreen &&
        ref.read(phoneProvider).permission(PhoneAbility.screen) !=
            PermissionState.granted;
    if (!canOffer) return _askWhere();
    final name = (_agent ?? _usualAgent)?.name;
    setState(() => _after = OfferApps(nameOrUsual(name ?? '', context.words)));
  }

  void _askWhere() {
    final channels = _phone.channels.all.value;
    if (channels.isEmpty || channels.any((channel) => channel.isConfigured)) {
      return _finishOnPhone();
    }
    setState(() => _after = const WriteWhere());
  }

  AgentProfile? get _usualAgent {
    final agents = _phone.agents.all.value;
    return agents.where((agent) => agent.isDefault).firstOrNull ??
        agents.firstOrNull;
  }

  /// What comes next opens below, so that it is there when the user comes back.
  void _showApps() {
    final navigator = AppNavigator.of(context);
    _askWhere();
    navigator.cover(const SettingsCover([OtherAppsSpot()]));
  }

  /// What came from version 1 is more than one agent, so the list is shown.
  void _finishOnPhone() => _finish(switch (_phone.state.value) {
    PhoneReady(movedIn: _?) when !_preferences.isWelcomed.value => null,
    _ => agentOnPhone(_fleet, _agent),
  });

  void _connect(ChannelView messenger) {
    final navigator = AppNavigator.of(context);
    _finish(null);
    navigator.go(Destination.server, [
      const ChannelsSpot(),
      ChannelSpot(messenger.id),
    ]);
  }

  void _choosePhone() {
    setState(() => _wantsPhone = true);
    if (_accounts.isEmpty) return _addAccount();
    _look();
  }

  void _addAccount() {
    _accountsBefore = {for (final account in _accounts) account.id};
    context.cover(const AddAccountCover());
  }

  /// Replaces what is here, which is not much yet. A backup without a password
  /// has no keys, so the account its agents use comes next.
  Future<void> _bringBack() => act(key: 'backup', () async {
    final isDone = await bringBackBackup(context, ref);
    if (!isDone || !mounted || _isOver) return;
    final navigator = AppNavigator.of(context);
    final provider = _phone.accounts.models.value.model?.provider;
    final isConnected = _accounts.isNotEmpty;
    _finish(null);
    if (!isConnected) navigator.cover(AddAccountCover(provider));
  });

  /// Which of the connected accounts the agent uses.
  Future<void> _chooseAccount() async {
    final choice = await showFcSheet<AccountChoice>(
      context,
      title: context.words.welcomeAccount,
      initial: 0.5,
      builder: (context) => const AccountSheet(),
    );
    if (!mounted) return;
    switch (choice) {
      case null:
        break;
      case UseAccount(:final account):
        await _think(account);
      case AddAnother():
        _addAccount();
    }
  }

  void _addMachine() {
    _machinesBefore = {for (final machine in _others) machine.id};
    context.cover(const AddMachineCover());
  }

  Future<void> _start() async {
    if (_isOver) return;
    AgentProfile? agent;
    final words = context.words;
    final name = nameOrUsual(_name.text, words);
    final isSaved = await act(() async {
      agent = await saveFirstAgent(
        _phone.agents,
        blank: blankAgent(_phone.agents.all.value),
        name: name,
        hue: _hue,
        soul: words.soulOf(_character, name),
        isOurs: words.isSoul,
      );
    });
    // Unless they went back in the meantime.
    if (!isSaved || !mounted || _wantsPhone == false) return;
    setState(() {
      _agent = agent;
      _after = const NowServer();
    });
  }

  Future<void> _startWithoutOld() async {
    if (!await confirmWithoutOld(context) || !mounted) return;
    await act(_phone.startWithoutOldVersion);
  }

  /// On the first page Back leaves the app, as on the first page of any app.
  void _back(WelcomeStep step) {
    switch (step) {
      case MeetAgent():
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _wantsPhone = false);
      case OfferApps() || WriteWhere():
        setState(() => _after = const NowServer());
      case NowServer() when _preferences.isWelcomed.value:
        _finishOnPhone();
      default:
        unawaited(SystemNavigator.pop());
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final isWelcomed = ref.watch(preferencesProvider).isWelcomed.watch(context);
    final next = stepOf(
      phone: phone.state.watch(context),
      hasAccount: phone.accounts.all
          .watch(context)
          .any((account) => account.isConfigured),
      isWelcomed: isWelcomed,
      wantsPhone: _wantsPhone,
      after: _after,
    );
    final step = _step = _isOver ? _step ?? next : next;
    final canLeave = isWelcomed && _arrived == null && !_isOver;
    final isMeeting = step is MeetAgent;
    // The agent is there, in the color it got.
    final isTheirs = isMeeting || (_agent != null && _after != null);
    final hasBack = isMeeting || step is OfferApps || step is WriteWhere;
    return PopScope(
      canPop: canLeave && !isMeeting && _after == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(step);
      },
      child: AgentTint(
        hue: isTheirs ? _hue : AgentHue.wing,
        child: Stage(
          share: step.orbShare,
          light: step.lightWith(isTheirs ? _hue : AgentHue.wing),
          orb: (size) => WingedOrb(
            size: size,
            hue: isTheirs ? _hue : AgentHue.coral,
            emoji: isTheirs ? firstEmoji : null,
            hasWings: !isTheirs && step is! CannotStart,
            state: step.orbState(isConnecting: _arrived != null),
          ),
          onBack: hasBack
              ? () => _back(step)
              : canLeave && _after == null
              ? context.leave
              : null,
          backIcon: hasBack ? FcIcon.back : FcIcon.close,
          backLabel: hasBack ? words.appBack : words.appClose,
          actions: _actions(context, step),
          child: KeyedSubtree(
            key: ValueKey(step.runtimeType),
            child: _view(context, step),
          ),
        ),
      ),
    );
  }

  Widget _view(BuildContext context, WelcomeStep step) => switch (step) {
    Waking() => WakingView(isSlow: _isSlow),
    ChooseHome() => ChooseHomeView(
      onPhone: _choosePhone,
      onOther: _addMachine,
      onLookAround: () => _finish(null),
      onBringBack: () => unawaited(_bringBack()),
      restore: _transfers.restore.value,
      onPrivacy: () => context.cover(const SettingsCover([PrivacySpot()])),
      connecting: _arrived?.nameWithin(context),
    ),
    MeetAgent() => MeetAgentView(
      name: _name,
      hue: _hue,
      onHue: (hue) {
        FcHaptics.selection();
        setState(() => _hue = hue);
      },
      character: _character,
      onCharacter: (character) => setState(() => _character = character),
      provider: providerInUse(context, _phone.accounts),
      onProvider: () => unawaited(_chooseAccount()),
    ),
    OfferApps(:final agent) => OfferAppsView(agent),
    NowServer() => const NowServerView(),
    WriteWhere() => WriteWhereView(onMessenger: _connect),
    MovingIn(:final done) => MovingInView(done),
    MovedIn(:final report) => MovedInView(
      report,
      heading: MovedHeading.new,
      onAddAccount: (id) => context.cover(AddAccountCover(id)),
      onSettings: (trail) => context.cover(SettingsCover(trail)),
      onRoutine: (routine) {
        final navigator = AppNavigator.of(context);
        _finish(null);
        navigator.go(Destination.routines, [routine]);
      },
    ),
    CannotStart(:final reason) => CannotStartView(reason),
  };

  Widget? _actions(BuildContext context, WelcomeStep step) {
    final words = context.words;
    return switch (step) {
      Waking() || ChooseHome() || MovingIn() => null,
      MeetAgent() => _button(words.welcomeNext, _start),
      MovedIn() => _button(
        words.welcomeNext,
        () => setState(() => _after = const NowServer()),
      ),
      OfferApps() => OfferAppsActions(onHow: _showApps, onLater: _askWhere),
      NowServer() => _button(words.welcomeNext, _goOnFromServer),
      // Each of the messengers above is as good.
      WriteWhere() => _button(
        words.welcomeWriteHere,
        _finishOnPhone,
        kind: FcButtonKind.secondary,
      ),
      CannotStart(:final reason) => CannotStartActions(
        isBusy: isBusy(),
        onRetry: () => act(_phone.restart),
        onWithoutOld: reason.canStartWithoutOld
            ? () => unawaited(_startWithoutOld())
            : null,
        onHelp: () => context.cover(const SettingsCover([HelpSpot()])),
      ),
    };
  }

  Widget _button(
    String label,
    VoidCallback onPressed, {
    FcButtonKind kind = FcButtonKind.primary,
  }) => FcButton(
    label: label,
    kind: kind,
    size: FcButtonSize.large,
    expand: true,
    busy: isBusy(),
    onPressed: onPressed,
  );
}
