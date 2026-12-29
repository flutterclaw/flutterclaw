import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/agent_look.dart';
import '../../../app/navigation/app_navigator.dart';
import '../../../app/needs_you.dart';
import '../../../app/services/app_services.dart';
import '../../../app/services/server_watch.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../channels/channel_words.dart';
import '../power_mode.dart';
import 'activity_section.dart' show recentChats;
import 'messengers_section.dart' show offeredFirst;

/// What the almost black page shows: the time, whether the agents answer, what
/// is wrong, the messengers and the last thing an agent did. Names only, because
/// whoever passes by can read it.
///
/// All of it is at another place every minute, so that nothing burns into the
/// screen.
class ServerModeFace extends ConsumerWidget {
  const ServerModeFace({
    required this.condition,
    required this.staysOnBattery,
    required this.onStayOnBattery,
    required this.onSetUp,
    super.key,
  });

  final PhoneCondition condition;
  final bool staysOnBattery;
  final ValueChanged<bool> onStayOnBattery;
  final VoidCallback onSetUp;

  static const int _across = 6;
  static const int _down = 7;

  /// Back and forth between 0 and [steps], one step a minute.
  static int _swing(int minute, int steps) {
    final at = minute % (steps * 2);
    return at < steps ? at : steps * 2 - at;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final type = context.type;
    final now = ref.watch(nowProvider)();
    final minute = now.minute;
    final x = _swing(minute, _across);
    final y = _swing(minute, _down);
    final quiet = type.callout.copyWith(color: context.colors.textSecondary);
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, size) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: size.maxHeight),
            child: Align(
              // Far where there is room, and a little where there is none.
              alignment: Alignment(
                x / _across * 2 - 1,
                (y / _down * 2 - 1) * 0.8,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: FcSpace.form),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    FcSpace.x4 + x * FcSpace.x1,
                    FcSpace.x4 + y * FcSpace.x1,
                    FcSpace.x4 + (_across - x) * FcSpace.x1,
                    FcSpace.x4 + (_down - y) * FcSpace.x1,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: FcSpace.x3,
                    children: [
                      WholeWords(
                        When.of(context).time(now),
                        textAlign: TextAlign.center,
                        style: type.hero.copyWith(
                          color: context.colors.textSecondary,
                        ),
                      ),
                      ..._states(context, ref),
                      ..._messengers(context, ref, quiet),
                      const _Activity(),
                      if (condition.isCharging || staysOnBattery)
                        WholeWords(
                          words.serverModeHow,
                          textAlign: TextAlign.center,
                          style: type.footnote.copyWith(
                            color: context.colors.textSecondary,
                          ),
                        ),
                      ..._buttons(context, ref),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _states(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final isAndroid = ref.watch(factsProvider).isAndroid;
    final phone = ref.watch(thisPhoneProvider);
    final isReady = phone.state.watch(context) is PhoneReady;
    final waiting = ref.watch(needsProvider).watch(context).length;
    final battery = condition.battery;
    Widget status(FcTone tone, String label) =>
        FcStatus(tone: tone, label: label, textAlign: TextAlign.center);
    return [
      if (!isReady)
        status(FcTone.danger, words.serverModeWait)
      else if (!condition.isOnline)
        status(FcTone.danger, words.serverModeOffline)
      else
        status(FcTone.success, words.serverModeOn),
      if (condition.isHot) status(FcTone.needsYou, words.serverHot),
      if (!condition.isCharging) ...[
        status(FcTone.needsYou, words.serverModeCharge),
        WholeWords(
          staysOnBattery
              ? words.serverBatteryAt(words.percent((battery ?? 0) / 100))
              : isAndroid || PowerMode.of(phone.settings).isDue(condition)
              ? words.serverDimUnplugged
              : words.serverModeUnplugged,
          textAlign: TextAlign.center,
          style: context.type.footnote.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ],
      if (waiting > 0) status(FcTone.needsYou, words.serverRequests(waiting)),
    ];
  }

  List<Widget> _messengers(
    BuildContext context,
    WidgetRef ref,
    TextStyle style,
  ) {
    final words = context.words;
    final used = [
      for (final channel in offeredFirst(
        ref.watch(thisPhoneProvider).channels.all.watch(context),
      ))
        if (channel.isConfigured && channel.isEnabled) channel,
    ];
    if (used.isEmpty) {
      return [
        WholeWords(
          words.serverModeNoLinks,
          textAlign: TextAlign.center,
          style: style,
        ),
      ];
    }
    return [
      for (final channel in used)
        FcStatus(
          tone: channelTone(channel),
          label: words.serverFacts(channel.name, words.channelState(channel)),
          textAlign: TextAlign.center,
        ),
    ];
  }

  List<Widget> _buttons(BuildContext context, WidgetRef ref) {
    final words = context.words;
    return [
      if (!condition.isCharging)
        FcButton(
          label: staysOnBattery
              ? words.serverModeUseCharger
              : words.serverModeUseBattery,
          kind: FcButtonKind.plain,
          onPressed: () => onStayOnBattery(!staysOnBattery),
        ),
      FcButton(
        label: words.serverModeSetup,
        kind: FcButtonKind.plain,
        onPressed: onSetUp,
      ),
      FcButton(
        label: ref.watch(factsProvider).isAndroid
            ? context.strings.close
            : words.serverModeEnd,
        kind: FcButtonKind.secondary,
        onPressed: () => context.leave(),
      ),
    ];
  }
}

/// Which agent of this phone did something last, and when.
class _Activity extends ConsumerWidget {
  const _Activity();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final machine = ref
        .watch(fleetProvider)
        .machines
        .watch(context)
        .where((machine) => machine.kind == MachineKind.phone)
        .firstOrNull;
    return machine == null
        ? const SizedBox.shrink()
        : _LastActivity(machine, key: ValueKey(machine.id));
  }
}

class _LastActivity extends StatefulWidget {
  const _LastActivity(this.machine, {super.key});

  final Machine machine;

  @override
  State<_LastActivity> createState() => _LastActivityState();
}

class _LastActivityState extends State<_LastActivity> {
  late final ChatFeed _chats = recentChats(widget.machine);

  @override
  void dispose() {
    _chats.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    ChatSummary? last;
    for (final chat in _chats.state.watch(context).chats) {
      final at = chat.lastActiveAt;
      if (at == null) continue;
      if (chat.isRunning) {
        last = chat;
        break;
      }
      if (last == null || at.isAfter(last.lastActiveAt!)) last = chat;
    }
    if (last == null) return const SizedBox.shrink();
    final agent = agentOf(context, widget.machine, last.ref.agentId);
    return WholeWords(
      last.isRunning
          ? words.appWorking(agent.name)
          : words.serverModeLast(
              words.serverFacts(
                agent.name,
                When.of(context).inList(last.lastActiveAt!),
              ),
            ),
      textAlign: TextAlign.center,
      style: context.type.callout.copyWith(color: context.colors.textSecondary),
    );
  }
}
