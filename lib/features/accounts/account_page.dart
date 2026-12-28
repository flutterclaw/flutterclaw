import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'account_keys.dart';
import 'account_models.dart';
import 'account_problem.dart';
import 'check_now.dart';
import 'context_window.dart';
import 'health_words.dart';
import 'key_words.dart';

/// One account: how it is connected, its models, and the way out of it.
class AccountPage extends ConsumerWidget {
  const AccountPage({required this.providerId, super.key});

  final String providerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref
        .watch(thisPhoneProvider)
        .accounts
        .all
        .watch(context)
        .where((view) => view.id == providerId)
        .firstOrNull;
    return PhoneGate(
      title: account?.name ?? context.words.accountsTitle,
      child: account == null || !account.isConfigured
          ? _NotConnected(account: account)
          : _Account(
              key: ValueKey(account.id),
              account: account,
              // From here, because this context outlives the connection.
              onDisconnected: () {
                if (context.mounted) context.leave();
              },
            ),
    );
  }
}

class _NotConnected extends StatelessWidget {
  const _NotConnected({required this.account});

  final ProviderView? account;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = this.account;
    return FcPage(
      title: account?.name ?? words.accountsTitle,
      grouped: true,
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: FcEmpty(
              art: account == null
                  ? null
                  : Mark.provider(
                      account.id,
                      name: account.name,
                      size: FcSpace.x12,
                    ),
              title: account == null
                  ? words.accountsGone
                  : words.accountsNotConnected(account.name),
              action: account == null ? null : words.accountsConnect,
              onAction: account == null
                  ? null
                  : () => context.cover(AddAccountCover(account.id)),
            ),
          ),
        ),
      ],
    );
  }
}

class _Account extends ConsumerStatefulWidget {
  const _Account({
    required this.account,
    required this.onDisconnected,
    super.key,
  });

  final ProviderView account;
  final VoidCallback onDisconnected;

  @override
  ConsumerState<_Account> createState() => _AccountState();
}

class _AccountState extends ConsumerState<_Account> with Acting {
  final _query = TextEditingController();
  int _asked = 0;

  Accounts get _accounts => ref.read(thisPhoneProvider).accounts;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() => act(
    () async {
      await _accounts.modelsOf(widget.account.id, refresh: true);
      if (mounted) setState(() => _asked++);
    },
    key: 'models',
    say: _say,
  );

  String _say(Trouble trouble) =>
      context.words.companyTrouble(trouble, widget.account.name);

  Future<void> _disconnect() async {
    final words = context.words;
    final account = widget.account;
    final phone = ref.read(thisPhoneProvider);
    final losses = Losses(
      account.id,
      phone.accounts.models.value,
      phone.agents.all.value,
      hasOther: phone.accounts.all.value.any(
        (view) => view.isConfigured && view.id != account.id,
      ),
    );
    final sure = await showFcConfirm(
      context,
      title: words.accountsDisconnectTitle(account.name),
      message: [
        if (account.isCustom)
          words.accountsDisconnectServer
        else
          words.accountsDisconnectKey,
        if (losses.isDefault)
          losses.hasOther
              ? words.accountsDisconnectNext
              : words.accountsDisconnectDefault,
        if (losses.agents case [final agent])
          words.accountsDisconnectAgent(agent)
        else if (losses.agents.isNotEmpty)
          words.accountsDisconnectAgents(losses.agents.length),
        if (losses.fallbacks > 0) words.accountsDisconnectFallbacks,
      ].join('\n'),
      confirm: words.accountsDisconnect,
      destructive: true,
    );
    if (!sure || !mounted) return;
    final onDisconnected = widget.onDisconnected;
    await act(() async {
      await _accounts.disconnect(account.id);
      onDisconnected();
    }, key: 'disconnect');
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    final health = healthOf(account);
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final replace = account.isCustom
        ? words.accountsChangeServer
        : hasSignedIn(account)
        ? words.accountsSignInAgain
        : words.accountsReplaceKey;
    return FcPage(
      title: account.name,
      grouped: true,
      onRefresh: _refresh,
      slivers: [
        SliverToBoxAdapter(child: _Header(account: account)),
        if (health != AccountHealth.connected)
          SliverToBoxAdapter(
            child: AccountProblem(account: account, health: health),
          ),
        SliverToBoxAdapter(child: CheckNow(account: account)),
        if (account.keys.any((key) => !key.isSignedIn))
          SliverToBoxAdapter(child: AccountKeys(account: account)),
        SliverToBoxAdapter(
          child: FcSection(
            footer: account.isCustom ? '${account.baseUrl}' : null,
            children: [
              // Where only this helps, the card above offers it already.
              if (health != AccountHealth.keyRefused &&
                  health != AccountHealth.signedOut)
                FcButtonRow(
                  label: replace,
                  icon: FcIcon.key,
                  onPressed: () => context.cover(AddAccountCover(account.id)),
                ),
              FcButtonRow(
                label: words.accountsDisconnect,
                icon: FcIcon.signOut,
                destructive: true,
                busy: isBusy('disconnect'),
                onPressed: () => unawaited(_disconnect()),
              ),
            ],
          ),
        ),
        if (account.isCustom)
          SliverToBoxAdapter(
            child: ContextWindowSection(providerId: account.id),
          ),
        Loaded<List<ModelInfo>>.sliver(
          about: (
            account.id,
            account.modelCount,
            _asked,
            contextWindowOf(settings, account.id),
          ),
          load: () => _accounts.modelsOf(account.id),
          builder: (context, models, _) => AccountModels(
            models: models,
            query: _query,
            isAsking: isBusy('models'),
            onAsk: () => unawaited(_refresh()),
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.account});

  final ProviderView account;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final health = healthOf(account);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        FcWidth.of(context).margin,
        FcSpace.x4,
        FcWidth.of(context).margin,
        0,
      ),
      child: MergeSemantics(
        child: Column(
          children: [
            Mark.provider(
              account.id,
              name: account.name,
              size: FcSpace.x12 + FcSpace.x6,
            ),
            const SizedBox(height: FcSpace.x3),
            FcStatus(tone: toneOf(health), label: words.accountState(health)),
            if (words.accountProof(account) case final proof
                when proof.isNotEmpty) ...[
              const SizedBox(height: FcSpace.x1),
              Text(
                proof,
                textAlign: TextAlign.center,
                style: context.type.callout.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
