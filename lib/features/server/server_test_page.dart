import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'power_mode.dart';
import 'self_check.dart';

/// Looks at everything that others need to reach the agents of this phone, and
/// leads to where it is mended.
class ServerTestPage extends StatelessWidget {
  const ServerTestPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.serverTest, child: const _Test());
}

class _Test extends ConsumerStatefulWidget {
  const _Test();

  @override
  ConsumerState<_Test> createState() => _TestState();
}

class _TestState extends ConsumerState<_Test> {
  late final SelfCheck _check = SelfCheck(
    phone: ref.read(thisPhoneProvider),
    outside: ref.read(outsideProvider),
    notices: ref.read(noticesProvider),
    server: ref.read(serverWatchProvider),
    readings: ref.read(phoneProvider),
    now: ref.read(nowProvider),
    isAndroid: ref.read(factsProvider).isAndroid,
  );

  /// The user may have mended something in the settings of the system.
  late final AppLifecycleListener _life = AppLifecycleListener(
    onResume: _lookAgain,
  );

  late final StreamSubscription<bool> _served;

  /// Null for a line that is being looked at.
  Map<CheckLine, Finding?> _found = const {};
  int _run = 0;
  bool _isShown = false;

  @override
  void initState() {
    super.initState();
    _life;
    _served = ref
        .read(serverWatchProvider)
        .isServed
        .changes
        .listen((_) => _lookAgain());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // False while another page covers this one, such as that of an account.
    final isShown = TickerMode.valuesOf(context).enabled;
    if (isShown && !_isShown) {
      _found.isEmpty ? unawaited(_look()) : _lookAgain();
    }
    _isShown = isShown;
  }

  @override
  void dispose() {
    _life.dispose();
    unawaited(_served.cancel());
    super.dispose();
  }

  bool get _isRunning => _found.values.contains(null);

  int get _problems =>
      _found.values.where((finding) => finding?.mark == CheckMark.bad).length;

  /// Only when there was something to mend.
  void _lookAgain() {
    if (_isRunning || _found.values.every((f) => f?.fix == null)) return;
    unawaited(_look());
  }

  Future<void> _look() async {
    final run = ++_run;
    final lines = _check.lines;
    _found = {for (final line in lines) line: null};
    await [
      for (final line in lines)
        _check.look(line).then((finding) {
          if (mounted && run == _run) setState(() => _found[line] = finding);
        }),
    ].wait;
  }

  Future<void> _mend(Finding finding) async {
    final about = finding.about ?? '';
    final outside = ref.read(outsideProvider);
    switch (finding.fix) {
      case null:
        return;
      case Fix.turnOn:
        final settings = ref.read(thisPhoneProvider).settings;
        await attempt(
          context,
          () => settings.set(PowerMode.path, PowerMode.always.setting),
        );
        _lookAgain();
      case Fix.start:
        await attempt(
          context,
          () => PowerMode.start(
            ref.read(thisPhoneProvider).settings,
            ref.read(serverWatchProvider),
          ),
        );
      case Fix.battery:
        await attempt(context, outside.askForBackground);
      case Fix.systemSettings:
        await attempt(context, outside.openSystemSettings);
      case Fix.serverMode:
        context.cover(const ServerModeCover());
      case Fix.addAccount:
        context.cover(const AddAccountCover());
      case Fix.account:
        context.open(AccountSpot(about));
      case Fix.messengers:
        context.open(const ChannelsSpot());
      case Fix.messenger:
        context.open(ChannelSpot(about));
      case Fix.connections:
        context.open(const ConnectionsSpot());
      case Fix.notices:
        context.open(const NotificationsSpot());
      case Fix.space:
        context.open(const StorageSpot());
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final problems = _problems;
    final (state, text, tone) = _isRunning
        ? (words.serverTestRunning, null, FcTone.neutral)
        : problems == 0
        ? (words.serverTestFine, words.serverTestFineWhy, FcTone.success)
        : (
            words.serverTestProblems(problems),
            words.serverTestProblemsWhy,
            FcTone.danger,
          );
    return FcPage(
      title: words.serverTest,
      grouped: true,
      slivers: [
        SliverToBoxAdapter(
          child: Semantics(
            liveRegion: true,
            child: PageHead(
              icon: FcIcon.server,
              title: state,
              subtitle: text,
              tone: tone,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              for (final MapEntry(key: line, value: finding) in _found.entries)
                _Line(
                  line,
                  finding,
                  key: ValueKey(line),
                  onMend: () => unawaited(_mend(finding!)),
                ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: words.serverTestAgain,
                busy: _isRunning,
                onPressed: () => setState(() => unawaited(_look())),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.line, this.finding, {required this.onMend, super.key});

  final CheckLine line;
  final Finding? finding;
  final VoidCallback onMend;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final finding = this.finding;
    final (icon, tone) = switch (finding?.mark) {
      null => (FcIcon.waiting, FcTone.neutral),
      CheckMark.good => (FcIcon.check, FcTone.success),
      CheckMark.note => (FcIcon.info, FcTone.info),
      CheckMark.bad => (FcIcon.warning, FcTone.danger),
    };
    return FcRow(
      icon: icon,
      iconTone: tone,
      title: line.nameIn(words),
      subtitle: finding == null
          ? words.serverTestRunning
          : finding.textIn(words, When.of(context)),
      onTap: finding?.fix == null ? null : onMend,
    );
  }
}
