import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../reach.dart';

/// Everybody who may use this phone, those who are connected first.
class AccessList extends ConsumerWidget {
  const AccessList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final connections = ref.watch(thisPhoneProvider).connections;
    final online = connections.online.watch(context);
    final clients = sortClients(connections.clients.watch(context), online);
    if (clients.isEmpty) return const SliverToBoxAdapter();
    return FcSliverSection(
      header: words.phoneHasAccess,
      itemCount: clients.length,
      findChildIndexCallback: (key) {
        final index = clients.indexWhere(
          (client) => key == ValueKey(client.id),
        );
        return index < 0 ? null : index;
      },
      itemBuilder: (_, index) {
        final client = clients[index];
        return _ClientRow(
          client,
          isOnline: online.contains(client.id),
          // The row goes away before the access has ended.
          onEnd: () => unawaited(endAccess(context, connections, client)),
          key: ValueKey(client.id),
        );
      },
    );
  }
}

extension ClientLook on ClientRecord {
  FcIcon get icon => switch (kind) {
    ClientKind.login => FcIcon.computer,
    ClientKind.accessKey => FcIcon.key,
    ClientKind.peerKey => FcIcon.agents,
    ClientKind.device => FcIcon.phone,
  };
}

/// "Online now", "Last used yesterday", "Never used".
String lastUseOf(
  BuildContext context,
  ClientRecord client, {
  required bool isOnline,
}) => switch (client.lastUsedAt) {
  _ when isOnline => context.words.phoneOnline,
  final last? => context.words.phoneLastUsed(
    When.of(context).within.full(last),
  ),
  null => context.words.phoneNeverUsed,
};

/// Asks, and takes the access of [client] away. Whether it is gone.
///
/// [context] has to outlive what shows the client.
Future<bool> endAccess(
  BuildContext context,
  Connections connections,
  ClientRecord client,
) async {
  final words = context.words;
  final isSure = await showFcConfirm(
    context,
    title: words.phoneEndAsk(client.label),
    message: switch (client.kind) {
      ClientKind.login => words.phoneEndWhy,
      ClientKind.device => words.phoneEndDeviceWhy,
      ClientKind.accessKey || ClientKind.peerKey => words.phoneEndKeyWhy,
    },
    confirm: words.phoneEnd,
    destructive: true,
  );
  if (!isSure || !context.mounted) return false;
  return attempt(
    context,
    () => connections.revoke(client.id),
    done: words.phoneEnded(client.label),
  );
}

class _ClientRow extends StatelessWidget {
  const _ClientRow(
    this.client, {
    required this.isOnline,
    required this.onEnd,
    super.key,
  });

  final ClientRecord client;
  final bool isOnline;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final spot = ConnectionSpot(client.id);
    final end = FcAction(
      label: words.phoneEnd,
      icon: FcIcon.lock,
      destructive: true,
      onSelected: onEnd,
    );
    return FcSwipe(
      trailing: [end],
      child: FcRow(
        icon: client.icon,
        iconTone: isOnline ? FcTone.success : FcTone.neutral,
        title: client.label,
        subtitle: lastUseOf(context, client, isOnline: isOnline),
        selected: context.showsBeside(spot),
        onTap: () => context.open(spot),
        menu: [end],
      ),
    );
  }
}
