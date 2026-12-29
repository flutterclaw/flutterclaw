import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/needs_you.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/parts/code_to_scan.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../this_phone/parts/address_card.dart';
import '../../this_phone/reach.dart';

/// Whether apps of other devices can connect, where they find this phone, and
/// who has access.
class ServerConnections extends ConsumerStatefulWidget {
  const ServerConnections({super.key});

  @override
  ConsumerState<ServerConnections> createState() => _ServerConnectionsState();
}

class _ServerConnectionsState extends ConsumerState<ServerConnections>
    with Acting<ServerConnections> {
  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final isReady = phone.state.watch(context) is PhoneReady;
    final reach = Reach(phone.connections.status.watch(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          header: words.serverConnections,
          footer: reach.isAlone ? words.phoneNoNetwork : null,
          children: [
            FcSwitchRow(
              icon: FcIcon.network,
              iconTone: reach.isOpen ? FcTone.info : FcTone.neutral,
              title: words.serverLan,
              subtitle: isBusy() ? words.phoneChanging : words.serverLanWhy,
              value: reach.isOpen,
              busy: isBusy(),
              onChanged: isReady
                  ? (isOpen) => act(
                      () => phone.connections.setReach(
                        isOpen ? GatewayReach.network : GatewayReach.loopback,
                      ),
                    )
                  : null,
            ),
            if (reach.addressesOf(GatewayPort.hermes).firstOrNull
                case (_, final address)?)
              _Address(address),
            const _Who(),
          ],
        ),
        const PortProblems(),
      ],
    );
  }
}

class _Address extends StatelessWidget {
  const _Address(this.address);

  final String address;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcRow(
      icon: FcIcon.scan,
      iconTone: FcTone.info,
      title: words.serverAddress,
      subtitle: address,
      disclosure: false,
      trailing: FcIconButton(
        icon: FcIcon.copy,
        label: words.serverAddressCopy,
        onPressed: () => unawaited(copyText(context, address)),
      ),
      onTap: () => unawaited(
        showFcSheet<void>(
          context,
          title: words.phoneAddress,
          builder: (context) => _Code(address),
        ),
      ),
    );
  }
}

/// The address for the camera of another device.
class _Code extends StatelessWidget {
  const _Code(this.address);

  final String address;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(FcSpace.x6),
      child: Column(
        spacing: FcSpace.x5,
        children: [
          CodeToScan(address, label: context.words.phoneCodeLabel),
          // Addresses are read from left to right in every language.
          Directionality(
            textDirection: TextDirection.ltr,
            child: WholeWords(
              address,
              textAlign: TextAlign.center,
              style: context.type.headline.copyWith(color: context.colors.text),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Who extends ConsumerWidget {
  const _Who();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final connections = ref.watch(thisPhoneProvider).connections;
    final clients = connections.clients.watch(context).length;
    final online = connections.online.watch(context).length;
    final waiting = ref
        .watch(needsProvider)
        .watch(context)
        .where(
          (need) =>
              need is SignInNeed || need is PairingNeed || need is HelperNeed,
        )
        .length;
    final access = clients == 0
        ? words.serverWhoNone
        : words.serverWhoCount(clients);
    return FcRow(
      icon: FcIcon.computer,
      iconTone: FcTone.info,
      title: words.serverWho,
      subtitle: online == 0 ? access : words.serverWhoOnline(access, online),
      trailing: waiting == 0
          ? null
          : FcBadge(count: waiting, label: words.phoneWaiting(waiting)),
      selected: context.showsBeside(const ConnectionsSpot()),
      onTap: () => context.open(const ConnectionsSpot()),
    );
  }
}
