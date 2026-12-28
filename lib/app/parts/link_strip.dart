import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_core/fc_core.dart' show joinSentences;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../look/machines.dart';
import '../navigation/app_navigator.dart';
import '../services/app_services.dart';
import '../state/link_mood.dart';
import '../state/live_watch.dart';
import 'full_phone.dart';

/// Above the message field when the machine cannot be reached: what that means,
/// and one thing that helps. Takes no room when all is well.
class LinkStrip extends ConsumerWidget {
  const LinkStrip(this.machine, {this.canSendLater = true, super.key});

  final Machine machine;

  /// Whether what the user writes here waits until the machine is back.
  final bool canSendLater;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mood = ref.watch(linkMoodProvider(machine.id)).watch(context);
    final said = switch (mood) {
      LinkMood.fine || LinkMood.brief => null,
      _ when machine.kind == MachineKind.phone => _aboutPhone(context, ref),
      _ => _about(context, mood),
    };
    return SoftSize(
      alignment: Alignment.bottomCenter,
      child: switch (said) {
        null => const SizedBox(width: double.infinity),
        (:final text, :final action, :final onAction) => FcConnectionStrip(
          text: text,
          action: action,
          onAction: onAction,
          busy: machine.link.watch(context) is LinkConnecting,
          icon: mood == LinkMood.blocked ? FcIcon.warning : FcIcon.offline,
        ),
      },
    );
  }

  ({String text, String? action, VoidCallback? onAction}) _about(
    BuildContext context,
    LinkMood mood,
  ) {
    final words = context.words;
    final name = machine.nameIn(context);
    void fix() => context.cover(SettingsCover([MachineSpot(machine.id)]));
    if (mood == LinkMood.offline) {
      return (text: words.linkNoNetwork, action: null, onAction: null);
    }
    if (machine.link.watch(context) case LinkBlocked(:final trouble)) {
      return switch (trouble.kind) {
        TroubleKind.signInNeeded ||
        TroubleKind.signedOut ||
        TroubleKind.rejected => (
          text: words.linkSignedOut(name),
          action: words.linkSignIn,
          onAction: () => context.cover(SignInAgainCover(machine.id)),
        ),
        _ => (
          text: joinSentences([
            words.linkBlocked(name),
            words.trouble(trouble),
          ]),
          action: words.linkFix,
          onAction: fix,
        ),
      };
    }
    return (
      text: canSendLater ? words.linkGone(name) : words.linkGoneShort(name),
      action: words.linkFix,
      onAction: fix,
    );
  }

  ({String text, String? action, VoidCallback? onAction}) _aboutPhone(
    BuildContext context,
    WidgetRef ref,
  ) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    return switch (phone.state.watch(context)) {
      PhoneMovingIn() => (
        text: words.linkPhoneMovingIn,
        action: null,
        onAction: null,
      ),
      PhoneBroken(:final isStorageFull, :final missingBytes) => (
        text: isStorageFull
            ? words.storageFull(missingBytes)
            : words.linkPhoneBroken,
        action: words.appTryAgain,
        onAction: phone.restart,
      ),
      PhoneReady() when phone.storage.data.watch(context).isFull => (
        text: words.linkPhoneCannotStore,
        action: words.linkLookAgain,
        onAction: () => unawaited(lookForSpace(context, phone.storage)),
      ),
      PhoneStarting() || PhoneReady() => (
        text: words.linkPhoneStarting,
        action: null,
        onAction: null,
      ),
    };
  }
}

/// For the subtitle of a page about [machine]: "Reconnecting…" while that is the
/// case, otherwise [usually].
String? linkSubtitle(
  BuildContext context,
  WidgetRef ref,
  Machine machine, {
  String? usually,
}) => switch (ref.watch(linkMoodProvider(machine.id)).watch(context)) {
  LinkMood.fine => usually,
  LinkMood.brief => context.words.linkReconnecting,
  LinkMood.gone ||
  LinkMood.offline ||
  LinkMood.blocked => _state(context, machine),
};

String _state(BuildContext context, Machine machine) =>
    machine.link.watch(context) is LinkConnecting
    ? context.words.linkReconnecting
    : context.words.linkOffline;
