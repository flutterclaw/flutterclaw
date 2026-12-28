import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/owner.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'guides/guide_frame.dart';
import 'parts/access_list.dart';

/// One app or computer that may connect.
class ConnectionPage extends ConsumerWidget {
  const ConnectionPage({required this.clientId, super.key});

  final String clientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final client = ref
        .watch(thisPhoneProvider)
        .connections
        .clients
        .watch(context)
        .where((client) => client.id == clientId)
        .firstOrNull;
    if (client == null) {
      return FcPage(
        title: words.phoneAccess,
        grouped: true,
        child: Center(
          child: SingleChildScrollView(
            child: FcEmpty(
              icon: FcIcon.lock,
              title: words.phoneGone,
              text: words.phoneGoneWhy,
            ),
          ),
        ),
      );
    }
    return _ConnectionView(
      client,
      key: ValueKey(clientId),
      // This page is still there when the client no longer is.
      onEnd: () async {
        final connections = ref.read(thisPhoneProvider).connections;
        final isGone = await endAccess(context, connections, client);
        if (isGone && context.mounted) context.leave();
      },
    );
  }
}

class _ConnectionView extends ConsumerStatefulWidget {
  const _ConnectionView(this.client, {required this.onEnd, super.key});

  final ClientRecord client;
  final VoidCallback onEnd;

  @override
  ConsumerState<_ConnectionView> createState() => _ConnectionViewState();
}

class _ConnectionViewState extends ConsumerState<_ConnectionView>
    with Acting<_ConnectionView> {
  ClientRecord get client => widget.client;
  Connections get _connections => ref.read(thisPhoneProvider).connections;

  Future<void> _setPowers({bool? canApprove, bool? canAdminister}) async {
    final isMore = canApprove ?? canAdminister ?? false;
    final reason = context.words.appOwnerAccess;
    if (isMore && !await isOwner(context, ref, reason: reason)) return;
    if (!mounted) return;
    await act(
      key: canApprove == null ? 'change' : 'approve',
      () => _connections.setPowers(
        client.id,
        canApprove: canApprove ?? client.canApprove,
        canAdminister: canAdminister ?? client.canAdminister,
      ),
    );
  }

  Future<void> _rename() async {
    final words = context.words;
    final name = await showFcPrompt(
      context,
      title: words.phoneRename,
      confirm: words.appSave,
      initial: client.label,
    );
    final next = name?.trim() ?? '';
    if (next.isEmpty || next == client.label || !mounted) return;
    await act(key: 'name', () => _connections.rename(client.id, next));
  }

  Future<void> _renew() async {
    final words = context.words;
    final isSure = await showFcConfirm(
      context,
      title: words.phoneRenewAsk,
      message: words.phoneRenewWhy(client.label),
      confirm: words.phoneRenew,
    );
    if (!isSure || !mounted) return;
    if (!await isOwner(context, ref, reason: words.appOwnerKey)) return;
    if (!mounted) return;
    AccessKey? key;
    await act(key: 'renew', () async {
      key = await _connections.renewKey(client.id);
    });
    if (key == null || !mounted) return;
    await showFcSheet<void>(
      context,
      title: words.phoneNewKey,
      scrolls: false,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(
          FcSpace.x5,
          FcSpace.x2,
          FcSpace.x5,
          FcSpace.x6,
        ),
        child: FreshKey(key!.key, label: words.phoneKeyLabel),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final isOnline = ref
        .watch(thisPhoneProvider)
        .connections
        .online
        .watch(context)
        .contains(client.id);
    final hasKey =
        client.kind == ClientKind.accessKey ||
        client.kind == ClientKind.peerKey;
    return FcPage(
      title: words.phoneAccess,
      grouped: true,
      items: [
        FcBarItem(
          id: 'rename',
          label: words.appRename,
          icon: FcIcon.edit,
          onPressed: _rename,
        ),
      ],
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            icon: client.icon,
            title: client.label,
            subtitle: switch (client.kind) {
              ClientKind.login => words.phoneKindLogin,
              ClientKind.accessKey => words.phoneKindKey,
              ClientKind.peerKey => words.phoneKindAgent,
              ClientKind.device => words.phoneKindDevice,
            },
            state: lastUseOf(context, client, isOnline: isOnline),
            tone: isOnline ? FcTone.success : FcTone.neutral,
          ),
        ),
        SliverToBoxAdapter(
          child: client.isPeer
              ? FcSection(
                  header: words.phoneMay,
                  footer: words.phoneAgentMayWhy,
                  children: [
                    FcRow(icon: FcIcon.chats, title: words.phoneAgentMay),
                  ],
                )
              : FcSection(
                  header: words.phoneMay,
                  footer: client.canAdminister
                      ? words.phoneMayChangeWarning
                      : words.phoneMayNote,
                  children: [
                    FcSwitchRow(
                      icon: FcIcon.approval,
                      title: words.phoneMayApprove,
                      subtitle: words.phoneMayApproveWhy,
                      value: client.canApprove,
                      busy: isBusy('approve'),
                      onChanged: (value) => _setPowers(canApprove: value),
                    ),
                    FcSwitchRow(
                      icon: FcIcon.settings,
                      title: words.phoneMayChange,
                      subtitle: words.phoneMayChangeWhy,
                      value: client.canAdminister,
                      busy: isBusy('change'),
                      onChanged: (value) => _setPowers(canAdminister: value),
                    ),
                  ],
                ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            header: words.phoneFacts,
            footer: client.app == null ? null : words.phoneFactsNote,
            children: [
              if (client.app case final app?)
                FcRow(title: words.phoneFactApp, value: words.revealed(app)),
              if (client.address case final address?)
                FcRow(title: words.phoneFactAddress, value: address),
              FcRow(
                title: words.phoneFactSince,
                value: when.date(client.createdAt),
              ),
              if (client.lastUsedAt case final last?)
                FcRow(title: words.phoneFactLast, value: when.full(last)),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              if (hasKey)
                FcButtonRow(
                  icon: FcIcon.key,
                  label: words.phoneNewKey,
                  busy: isBusy('renew'),
                  onPressed: _renew,
                ),
              FcButtonRow(
                icon: hasKey ? FcIcon.lock : null,
                label: words.phoneEnd,
                destructive: true,
                onPressed: widget.onEnd,
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
      ],
    );
  }
}
