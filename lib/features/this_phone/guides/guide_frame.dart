import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../parts/address_card.dart' show PortProblems;
import '../parts/phone_state.dart';
import '../reach.dart';

/// The scrolling content of a guide. As long as nobody can reach this phone, it
/// says so and offers to change that; an address that cannot work is not shown.
class GuideFrame extends ConsumerStatefulWidget {
  const GuideFrame({required this.port, required this.child, super.key});

  final GatewayPort port;

  /// Built only while there is an address for [port].
  final Widget child;

  @override
  ConsumerState<GuideFrame> createState() => _GuideFrameState();
}

class _GuideFrameState extends ConsumerState<GuideFrame>
    with Acting<GuideFrame> {
  @override
  Widget build(BuildContext context) {
    final phone = ref.watch(thisPhoneProvider);
    final reach = Reach(phone.connections.status.watch(context));
    final isReady = phone.state.watch(context) is PhoneReady;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        FcSpace.x5,
        FcSpace.x2,
        FcSpace.x5,
        FcSpace.x8 +
            MediaQuery.paddingOf(context).bottom +
            MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: !isReady
          ? _notReady(context)
          : !reach.isOpen
          ? _closed(context, phone.connections)
          : reach.isAlone
          ? _alone(context)
          : reach.addressFor(widget.port) != null
          ? widget.child
          : PortProblems(only: widget.port),
    );
  }

  Widget _notReady(BuildContext context) {
    final look = PhoneLook.watch(context, ref);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcEmpty(icon: FcIcon.phone, title: look.label),
        const PhoneObstacle(),
      ],
    );
  }

  Widget _alone(BuildContext context) => FcEmpty(
    icon: FcIcon.network,
    title: context.words.phoneNoNetworkTitle,
    text: context.words.phoneNoNetwork,
  );

  Widget _closed(BuildContext context, Connections connections) {
    final words = context.words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcEmpty(
          icon: FcIcon.lock,
          title: words.phoneClosed,
          text: words.phoneClosedWhy,
        ),
        FcButton(
          label: words.phoneOpenUp,
          size: FcButtonSize.large,
          expand: true,
          busy: isBusy(),
          onPressed: () =>
              act(() => connections.setReach(GatewayReach.network)),
        ),
        const SizedBox(height: FcSpace.x4),
        Text(
          ref.watch(factsProvider).isAndroid
              ? words.phoneReachNote
              : words.phoneReachNoteIos,
          textAlign: TextAlign.center,
          style: context.type.footnote.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// The best address of this phone for [use]. Only for use while building, below
/// a [GuideFrame].
String addressIn(BuildContext context, WidgetRef ref, GatewayPort use) =>
    Reach(ref.watch(thisPhoneProvider).connections.status.watch(context))
        .addressFor(use) ??
    '…';

/// A key that has just been made. It is never shown again.
class FreshKey extends StatelessWidget {
  const FreshKey(this.value, {this.label, super.key});

  final String value;
  final String? label;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CopyLine(value, label: label, isSecret: true),
      const SizedBox(height: FcSpace.x3),
      const OnlyOnce(),
    ],
  );
}

/// Says that a key is shown this one time.
class OnlyOnce extends StatelessWidget {
  const OnlyOnce({super.key});

  @override
  Widget build(BuildContext context) =>
      FcBanner(tone: FcTone.info, text: context.words.phoneKeyOnce);
}

/// Somebody has got in while the guide was open.
class GotIn extends StatelessWidget {
  const GotIn(this.name, {this.next, super.key});

  final String name;

  /// What is left to do on the other device.
  final String? next;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FcEmpty(
            art: FcIconView(
              FcIcon.done,
              size: 64,
              color: context.colors.tone(FcTone.success).solid,
            ),
            title: words.phoneGotIn(name),
            text: switch (next) {
              final next? => '$next ${words.phoneGotInWhy}',
              null => words.phoneGotInWhy,
            },
          ),
          FcButton(
            label: words.appDone,
            size: FcButtonSize.large,
            expand: true,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}
