import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/code_to_scan.dart';
import '../../../app/parts/page_head.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../reach.dart';

/// Where others find this phone: to read, to copy and to scan.
class AddressCard extends ConsumerWidget {
  const AddressCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final reach = Reach(
      ref.watch(thisPhoneProvider).connections.status.watch(context),
    );
    if (!reach.isOpen) return const SizedBox.shrink();
    if (reach.isAlone) {
      return Inset(
        top: FcSpace.x5,
        child: FcBanner(
          tone: FcTone.neutral,
          icon: FcIcon.network,
          text: words.phoneNoNetwork,
        ),
      );
    }
    final addresses = reach.addressesOf(GatewayPort.hermes);
    // The banner about the port says why.
    if (addresses.isEmpty) return const SizedBox.shrink();
    final (network, address) = addresses.first;
    final code = CodeToScan(address, label: words.phoneCodeLabel, size: 168);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: WholeWords(
            words.phoneAddress,
            style: context.type.heading.copyWith(color: context.colors.text),
          ),
        ),
        const SizedBox(height: FcSpace.x1),
        WholeWords(
          network.isPrivateNetwork
              ? words.phoneAddressVpn
              : words.phoneAddressWifi,
          style: context.type.callout.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
        const SizedBox(height: FcSpace.x4),
        CopyLine(address, isLarge: true),
        for (final (other, address) in addresses.skip(1)) ...[
          const SizedBox(height: FcSpace.x2),
          CopyLine(
            address,
            label: other.isPrivateNetwork
                ? words.phoneInVpn
                : words.phoneInWifi,
          ),
        ],
      ],
    );
    return Inset(
      top: FcSpace.x5,
      child: FcCard(
        padding: const EdgeInsets.all(FcSpace.x5),
        child: LayoutBuilder(
          builder: (context, size) => size.maxWidth < _sideBySide
              ? Column(
                  children: [
                    text,
                    const SizedBox(height: FcSpace.x5),
                    code,
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: FcSpace.x5),
                    code,
                  ],
                ),
        ),
      ),
    );
  }

  static const double _sideBySide = 520;
}

/// Ports that something else uses, and others instead of them.
class PortProblems extends ConsumerStatefulWidget {
  const PortProblems({this.only, super.key});

  /// Null for all.
  final GatewayPort? only;

  @override
  ConsumerState<PortProblems> createState() => _PortProblemsState();
}

class _PortProblemsState extends ConsumerState<PortProblems>
    with Acting<PortProblems> {
  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final reach = Reach(phone.connections.status.watch(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final broken in reach.problems)
          if (widget.only == null || widget.only == broken.use)
            Inset(
              top: FcSpace.x5,
              child: FcBanner(
                tone: FcTone.danger,
                text: switch (broken.use) {
                  GatewayPort.hermes => words.phonePortHermes(broken.port),
                  GatewayPort.openClaw => words.phonePortOpenClaw(broken.port),
                  GatewayPort.apiServer => words.phonePortAgents(broken.port),
                },
                action: isBusy(broken.use)
                    ? words.phoneChanging
                    : words.phonePortUse(reach.freePortFor(broken)),
                onAction: isBusy(broken.use)
                    ? null
                    : () => unawaited(
                        act(
                          key: broken.use,
                          () => phone.settings.set(
                            settingOf(broken.use),
                            reach.freePortFor(broken),
                          ),
                        ),
                      ),
              ),
            ),
      ],
    );
  }
}
