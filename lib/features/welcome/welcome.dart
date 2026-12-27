import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:flutter/widgets.dart';

import '../../app/look/machines.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/moved_in.dart';
import '../../app/parts/restore_backup.dart';
import '../../app/parts/without_old.dart';
import '../../app/services/app_services.dart';
import '../../app/start_chat.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/preferences.dart';
import '../../app/state/transfer_run.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/account_sheet.dart';
import 'parts/choose_home.dart';
import 'parts/first_agent.dart';
import 'parts/meet_agent.dart';
import 'parts/moving.dart';
import 'parts/stage.dart';
import 'parts/winged_orb.dart';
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
    if (!_isInFront || isBusy() || isBusy('backup')) return;
    if (_arrived case final machine?) {
      final agents = machine.agents.all.value;
      if (agents.isNotEmpty || _hasWaited) _finishSoon(() => _usual(agents));
      return;
    }
    // The agent has a name already: from another day, or because the app was
    // closed at the last moment.
    final wantsPhone = _wantsPhone ?? !_preferences.isWelcomed.value;
    if (wantsPhone && _accounts.isNotEmpty && _hasNamedAgent) {
      if (_phone.state.value case PhoneReady(movedIn: null)) {
        _finishSoon(_onPhone);
      }
    }
  }

  void _showRestore() => setState(() {});

  /// [_look] may be called while the navigator tells its listeners. Whoever moved
  /// it may be about to open a chat, which must not be replaced.
  void _finishSoon(AgentSummary? Function() agent) => scheduleMicrotask(() {
    if (mounted && _isInFront) _finish(agent());
  });

  static AgentSummary? _usual(List<AgentSummary> agents) =>
      agents.where((agent) => agent.isDefault).firstOrNull ??
      agents.firstOrNull;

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
  Future<void> _think(ProviderView account) => act(key: 'account', () async {
    final models = _phone.accounts.models;
    final model = models.value.model;
    if (model?.provider == account.id) return;
    final offered = await _phone.accounts.modelsOf(account.id);
    if (offered.firstOrNull case final best? when models.value.model == model) {
      await _phone.accounts.setDefault(best.ref);
    }
  });

  /// The agent of this phone, as the lists of the app know it.
  AgentSummary? _onPhone([AgentProfile? saved]) {
    final machine = _fleet.machines.value
        .where((m) => m.kind == MachineKind.phone)
        .firstOrNull;
    if (machine == null) return null;
    final agents = machine.agents.all.value;
    return agents.where((a) => a.id == saved?.id).firstOrNull ??
        _usual(agents) ??
        (saved == null
            ? null
            : AgentSummary(
                machineId: machine.id,
                id: saved.id,
                name: saved.name,
                emoji: saved.emoji,
              ));
  }

  /// The end of the first start: a chat with [agent], or the empty app.
  void _finish(AgentSummary? agent) {
    if (!mounted || _isOver) return;
    _isOver = true;
    _preferences.isWelcomed.value = true;
    if (agent == null) {
      AppNavigator.of(context).go(Destination.chats);
    } else {
      startChat(context, ref, agent: agent);
    }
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
    if (isSaved && _wantsPhone != false) _finish(_onPhone(agent));
  }

  Future<void> _startWithoutOld() async {
    if (!await confirmWithoutOld(context) || !mounted) return;
    await act(_phone.startWithoutOldVersion);
  }

  /// On the first page Back leaves the app, as on the first page of any app.
  void _back(WelcomeStep step) {
    if (step is MeetAgent) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _wantsPhone = false);
    } else {
      unawaited(SystemNavigator.pop());
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final isWelcomed = ref.watch(preferencesProvider).isWelcomed.watch(context);
    final step = stepOf(
      phone: phone.state.watch(context),
      hasAccount: phone.accounts.all
          .watch(context)
          .any((account) => account.isConfigured),
      isWelcomed: isWelcomed,
      wantsPhone: _wantsPhone,
    );
    final canLeave = isWelcomed && _arrived == null;
    final isMeeting = step is MeetAgent;
    return PopScope(
      canPop: canLeave && !isMeeting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back(step);
      },
      child: AgentTint(
        hue: isMeeting ? _hue : AgentHue.wing,
        child: Stage(
          share: switch (step) {
            Waking() => 0.6,
            ChooseHome() => 0.38,
            MovingIn() => 0.46,
            CannotStart() => 0.36,
            MeetAgent() || MovedIn() => 0.26,
          },
          light: switch (step) {
            MeetAgent() => _hue,
            CannotStart() => AgentHue.graphite,
            _ => AgentHue.wing,
          },
          orb: (size) => WingedOrb(
            size: size,
            hue: isMeeting ? _hue : AgentHue.coral,
            emoji: isMeeting ? firstEmoji : null,
            hasWings: !isMeeting && step is! CannotStart,
            state: switch (step) {
              MovingIn() => OrbState.working,
              CannotStart() => OrbState.off,
              _ when _arrived != null => OrbState.working,
              _ => OrbState.idle,
            },
          ),
          onBack: isMeeting
              ? () => _back(step)
              : canLeave
              ? context.leave
              : null,
          backIcon: isMeeting ? FcIcon.back : FcIcon.close,
          backLabel: isMeeting ? words.appBack : words.appClose,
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
    Waking() =>
      _isSlow
          ? Text(
              context.words.welcomeWaking,
              textAlign: TextAlign.center,
              style: context.type.callout.copyWith(
                color: context.colors.textSecondary,
              ),
            )
          : const SizedBox.shrink(),
    ChooseHome() => ChooseHomeView(
      onPhone: _choosePhone,
      onComputer: _addMachine,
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
    MovingIn(:final done) => MovingInView(done),
    MovedIn(:final report) => MovedInView(
      report,
      heading: MovedHeading.new,
      onAddAccount: (id) => context.cover(AddAccountCover(id)),
      onSettings: (trail) => context.cover(SettingsCover(trail)),
    ),
    CannotStart(:final reason) => CannotStartView(reason),
  };

  Widget? _actions(BuildContext context, WelcomeStep step) {
    final words = context.words;
    return switch (step) {
      Waking() || ChooseHome() || MovingIn() => null,
      MeetAgent() => FcButton(
        label: words.welcomeStart,
        size: FcButtonSize.large,
        expand: true,
        busy: isBusy(),
        onPressed: _start,
      ),
      MovedIn() => FcButton(
        label: words.welcomeMovedGo,
        size: FcButtonSize.large,
        expand: true,
        onPressed: () => _finish(null),
      ),
      CannotStart(:final reason) => CannotStartActions(
        isBusy: isBusy(),
        onRetry: () => act(_phone.restart),
        onWithoutOld: reason.canStartWithoutOld
            ? () => unawaited(_startWithoutOld())
            : null,
        onOther: _addMachine,
        onHelp: () => context.cover(const SettingsCover([HelpSpot()])),
      ),
    };
  }
}
