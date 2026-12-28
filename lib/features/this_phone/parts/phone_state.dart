import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/page_head.dart';
import '../../../app/parts/without_old.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';

/// How the agents of this phone are, in a few words.
@immutable
final class PhoneLook {
  const PhoneLook(this.tone, this.label, {this.isReady = false});

  /// Only for use while building.
  factory PhoneLook.watch(BuildContext context, WidgetRef ref) {
    final phone = ref.watch(thisPhoneProvider);
    final state = phone.state.watch(context);
    final isFull = phone.storage.data.watch(context).isFull;
    return state is PhoneReady && isFull
        ? PhoneLook(FcTone.danger, context.words.phoneFull, isReady: true)
        : PhoneLook.of(context.words, state);
  }

  factory PhoneLook.of(Words words, PhoneState state) => switch (state) {
    PhoneReady() => PhoneLook(FcTone.success, words.phoneReady, isReady: true),
    PhoneStarting() => PhoneLook(FcTone.neutral, words.phoneStarting),
    PhoneMovingIn() => PhoneLook(FcTone.info, words.phoneMovingIn),
    PhoneBroken() => PhoneLook(FcTone.danger, words.phoneBroken),
  };

  final FcTone tone;
  final String label;
  final bool isReady;
}

/// Why the agents of this phone are not there, and what helps. Takes no room
/// when they are.
class PhoneObstacle extends ConsumerStatefulWidget {
  const PhoneObstacle({super.key});

  @override
  ConsumerState<PhoneObstacle> createState() => _PhoneObstacleState();
}

class _PhoneObstacleState extends ConsumerState<PhoneObstacle>
    with Acting<PhoneObstacle> {
  Future<void> _startWithoutOld(ThisPhone phone) async {
    if (!await confirmWithoutOld(context) || !mounted) return;
    await act(phone.startWithoutOldVersion);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final type = context.type;
    final colors = context.colors;
    final card = switch (phone.state.watch(context)) {
      PhoneReady() || PhoneStarting() => null,
      PhoneMovingIn(:final done) => FcCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WholeWords(
              words.linkPhoneMovingIn,
              style: type.headline.copyWith(color: colors.text),
            ),
            const SizedBox(height: FcSpace.x3),
            FcProgress(value: done, label: words.phoneMovingIn),
            const SizedBox(height: FcSpace.x3),
            WholeWords(
              words.phoneMovingInWhy(words.percent(done)),
              style: type.callout.copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      ),
      PhoneBroken(
        :final isStorageFull,
        :final missingBytes,
        :final canStartWithoutOld,
        :final detail,
      ) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FcBanner(
              tone: FcTone.danger,
              text: switch (missingBytes) {
                _ when !isStorageFull => words.phoneBrokenWhy,
                final bytes? => words.phoneFullWhyBy(words.bytesToFree(bytes)),
                null => words.phoneFullWhy,
              },
              action: isBusy() ? words.phoneStarting : words.appTryAgain,
              onAction: isBusy() ? null : () => act(phone.restart),
            ),
            if (!isStorageFull) ...[
              const SizedBox(height: FcSpace.x2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: FcSpace.x4),
                child: WholeWords(
                  words.machinesDetail(detail),
                  style: type.footnote.copyWith(color: colors.textSecondary),
                ),
              ),
            ],
            if (canStartWithoutOld)
              FcButton(
                label: words.phoneWithoutOld,
                kind: FcButtonKind.plain,
                onPressed: isBusy()
                    ? null
                    : () => unawaited(_startWithoutOld(phone)),
              ),
          ],
        ),
    };
    return card == null
        ? const SizedBox.shrink()
        : Inset(top: FcSpace.x4, child: card);
  }
}
