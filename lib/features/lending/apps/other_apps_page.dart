import 'dart:async';

import 'package:fc_client/fc_client.dart' show ChatMessage, MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../app/start_chat.dart';
import '../../../words/words.dart';
import '../lending_watch.dart';
import 'allowed_apps.dart';
import 'waking_section.dart';

/// Whether agents may read, tap and type in the other apps of this phone, how to
/// turn that on, and what the user has allowed.
class OtherAppsPage extends ConsumerWidget {
  const OtherAppsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(phoneProvider);
    return LendingWatch(
      book: ref.watch(lendingProvider).book,
      phone: phone,
      builder: (context) => FcPage(
        title: words.appsTitle,
        grouped: true,
        slivers: [
          SliverList.list(
            children: [
              if (phone.permission(PhoneAbility.screen) ==
                  PermissionState.granted) ...[
                const _On(),
                const AllowedApps(),
                const WakingSection(),
                const _Can(),
              ] else ...[
                _Off(phone.switchOf(PhoneAbility.screen)),
                const _Can(),
                const WakingSection(),
              ],
            ],
          ),
          const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
        ],
      ),
    );
  }
}

class _On extends ConsumerWidget {
  const _On();

  /// One harmless errand, which goes the whole way: the question, the bar, the
  /// app and the answer.
  void _try(BuildContext context, WidgetRef ref) {
    // The usual one can be of another machine, which does not have these apps.
    final phones = [
      for (final machine in ref.read(fleetProvider).machines.value)
        if (machine.kind == MachineKind.phone) machine,
    ];
    final usual = usualAgent(ref);
    final agent = phones.any((phone) => phone.id == usual?.machineId)
        ? usual
        : phones.expand((phone) => phone.agents.all.value).firstOrNull;
    startChat(
      context,
      ref,
      agent: agent,
      message: ChatMessage(text: context.words.appsTryMessage),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    return FcSection(
      children: [
        FcRow(
          icon: FcIcon.screen,
          iconTone: FcTone.success,
          title: words.appsOnTitle,
          subtitle: words.appsOnText,
        ),
        FcButtonRow(
          label: words.appsTry,
          subtitle: words.appsTryMore,
          icon: FcIcon.play,
          onPressed: () => _try(context, ref),
        ),
      ],
    );
  }
}

class _Off extends ConsumerWidget {
  const _Off(this.why);

  final SwitchState? why;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final phone = ref.watch(phoneProvider);
    final isBlocked = why == SwitchState.blocked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          children: [
            FcRow(
              icon: FcIcon.screen,
              title: isBlocked ? words.appsBlockedTitle : words.appsOffTitle,
              subtitle: isBlocked ? words.appsBlockedText : words.appsOffText,
            ),
          ],
        ),
        if (!isBlocked)
          FcSection(
            header: words.appsHow,
            children: [
              FcRowSurface(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: FcSpace.x3),
                  child: Steps([
                    StepItem(words.appsStepOpen),
                    if (why == SwitchState.locked) ...[
                      StepItem(words.appsStepRefused),
                      StepItem(words.appsStepMenu),
                      StepItem(words.appsStepAgain),
                    ] else ...[
                      StepItem(words.appsStepFind),
                      StepItem(words.appsStepSwitch),
                    ],
                  ]),
                ),
              ),
              FcButtonRow(
                label: words.appsOpenSettings,
                icon: FcIcon.settings,
                onPressed: () => unawaited(
                  attempt(context, () => phone.request(PhoneAbility.screen)),
                ),
              ),
            ],
          ),
        FcSection(
          footer: words.appsAboveMore,
          children: [
            FcRow(
              icon: FcIcon.apps,
              title: words.appsAbove,
              value: phone.doors.opensFromAnywhere
                  ? words.lendingAllowed
                  : words.lendingSwitchOff,
              onTap: () => unawaited(
                attempt(
                  context,
                  () => phone.doors.openSettings(SettingsPage.aboveOthers),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// What agents do there, and what they never do.
class _Can extends StatelessWidget {
  const _Can();

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcSection(
      header: words.appsCan,
      children: [
        FcRow(
          icon: FcIcon.apps,
          title: words.appsCanRead,
          subtitle: words.appsCanReadMore,
        ),
        FcRow(
          icon: FcIcon.approval,
          title: words.appsCanAsk,
          subtitle: words.appsCanAskMore,
        ),
        FcRow(
          icon: FcIcon.lock,
          title: words.appsCanNever,
          subtitle: words.appsCanNeverMore,
        ),
      ],
    );
  }
}
