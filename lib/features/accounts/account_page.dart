import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/advanced_fold.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/loaded.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/name_in_bar.dart';
import '../../app/parts/page_head.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/services/built_in_ai.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'account_keys.dart';
import 'account_models.dart';
import 'account_problem.dart';
import 'built_in_page.dart';
import 'check_now.dart';
import 'companies.dart';
import 'context_window.dart';
import 'health_words.dart';
import 'key_words.dart';
import 'media_choices.dart';
import 'open_models_page.dart';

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
    // From here, because this context outlives the connection.
    void leave() {
      if (context.mounted) context.leave();
    }

    return PhoneGate(
      title: account?.name ?? context.words.accountsTitle,
      child: switch (account) {
        final account? when account.isConfigured => _Account(
          key: ValueKey(account.id),
          account: account,
          onDisconnected: leave,
        ),
        final account? when account.isCustom => _ServerOff(
          account: account,
          onRemoved: leave,
        ),
        _ => _NotConnected(account: account),
      },
    );
  }
}

/// Asks before [account] goes from this phone, and says what no longer works
/// then.
Future<bool> _isSure(
  BuildContext context,
  ThisPhone phone,
  ProviderView account,
) {
  final words = context.words;
  final losses = Losses(
    account.id,
    phone.accounts.models.value,
    phone.agents.all.value,
    hasOther: phone.accounts.all.value.any(
      (view) => view.isConfigured && view.id != account.id,
    ),
  );
  return showFcConfirm(
    context,
    title: account.isConfigured
        ? words.accountsDisconnectTitle(account.name)
        : words.accountsRemoveTitle(account.name),
    message: [
      if (account.isCustom)
        words.accountsDisconnectServer
      else if (companyOf(account.id).isBuiltIn)
        words.accountsDisconnectBuiltIn
      else if (companyOf(account.id).isDownloaded)
        words.accountsDisconnectOpenModels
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
      if (phone.mediaWork.of(MediaTask.makeImages).value.chosen.id ==
          account.id)
        words.accountsDisconnectPictures,
    ].join('\n'),
    confirm: account.isConfigured ? words.accountsDisconnect : words.appRemove,
    destructive: true,
  );
}

/// A server of one's own that is off, such as one whose address of version 1 this
/// version does not take. It has kept its name, its key and the agents that use
/// it.
class _ServerOff extends ConsumerStatefulWidget {
  const _ServerOff({required this.account, required this.onRemoved});

  final ProviderView account;
  final VoidCallback onRemoved;

  @override
  ConsumerState<_ServerOff> createState() => _ServerOffState();
}

class _ServerOffState extends ConsumerState<_ServerOff> with Acting, NameInBar {
  Future<void> _remove() async {
    final account = widget.account;
    final phone = ref.read(thisPhoneProvider);
    if (!await _isSure(context, phone, account) || !mounted) return;
    final onRemoved = widget.onRemoved;
    await act(() async {
      await phone.accounts.disconnect(account.id);
      onRemoved();
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    const health = AccountHealth.notConnected;
    return FcPage(
      title: inBar(account.name),
      grouped: true,
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            key: headKey,
            nameKey: nameKey,
            art: Mark.provider(
              account.id,
              name: account.name,
              size: PageHead.artSize,
            ),
            title: account.name,
            state: words.accountState(health),
            tone: toneOf(health),
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            footer: '${account.baseUrl}',
            children: [
              FcButtonRow(
                label: words.accountsConnect,
                icon: FcIcon.key,
                onPressed: () => context.cover(AddAccountCover(account.id)),
              ),
              FcButtonRow(
                label: words.appRemove,
                icon: FcIcon.delete,
                destructive: true,
                busy: isBusy(),
                onPressed: () => unawaited(_remove()),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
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

class _AccountState extends ConsumerState<_Account> with Acting, NameInBar {
  int _asked = 0;

  /// Stays as it was when the page was opened: nothing moves away from under the
  /// finger that adds or removes a key.
  late final bool _hasSeveralKeys = widget.account.keys.length > 1;

  Accounts get _accounts => ref.read(thisPhoneProvider).accounts;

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
    final account = widget.account;
    final phone = ref.read(thisPhoneProvider);
    if (!await _isSure(context, phone, account) || !mounted) return;
    final onDisconnected = widget.onDisconnected;
    await act(() async {
      await phone.accounts.disconnect(account.id);
      onDisconnected();
    }, key: 'disconnect');
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    final health = healthOf(account);
    final company = companyOf(account.id);
    final isBuiltIn = company.isBuiltIn;
    // It is connected, and the user has turned it off in the settings since.
    final waits =
        isBuiltIn &&
        ref.watch(builtInProvider).model.watch(context)?.readiness !=
            PhoneModelReadiness.ready;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final hasKeys = account.keys.any((key) => !key.isSignedIn);
    final hasOneKey = hasKeys && !_hasSeveralKeys;
    final replace = account.isCustom
        ? words.accountsChangeServer
        : hasSignedIn(account)
        ? words.accountsSignInAgain
        : words.accountsReplaceKey;
    return FcPage(
      title: inBar(account.name),
      grouped: true,
      controller: scroll,
      onRefresh: _refresh,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            key: headKey,
            nameKey: nameKey,
            art: Mark.provider(
              account.id,
              name: account.name,
              size: PageHead.artSize,
            ),
            title: account.name,
            subtitle: words.accountProof(account),
            state: waits ? null : words.accountState(health),
            tone: toneOf(health),
          ),
        ),
        if (waits)
          const SliverToBoxAdapter(child: BuiltInSetup())
        else if (health != AccountHealth.connected)
          SliverToBoxAdapter(
            child: AccountProblem(account: account, health: health),
          ),
        if (company.isDownloaded)
          const SliverToBoxAdapter(child: OpenModelList())
        else
          Loaded<List<ModelInfo>>.sliver(
            about: (
              account.id,
              account.modelCount,
              _asked,
              contextWindowOf(settings, account.id),
            ),
            load: () => _accounts.modelsOf(account.id),
            builder: (context, models, _) => SliverToBoxAdapter(
              child: AccountModels(
                account: account,
                models: models,
                isAsking: isBusy('models'),
                onAsk: () => unawaited(_refresh()),
              ),
            ),
          ),
        if (isBuiltIn) const SliverToBoxAdapter(child: BuiltInTraits()),
        if (company.isDownloaded)
          const SliverToBoxAdapter(child: OpenModelTraits()),
        SliverToBoxAdapter(child: MediaOfAccount(account.id)),
        SliverToBoxAdapter(child: CheckNow(account: account)),
        if (hasKeys && _hasSeveralKeys)
          SliverToBoxAdapter(child: AccountKeys(account: account)),
        SliverToBoxAdapter(
          child: FcSection(
            footer: account.isCustom ? '${account.baseUrl}' : null,
            children: [
              // Where only this helps, the card above offers it already.
              if (!company.isOnPhone &&
                  health != AccountHealth.keyRefused &&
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
        // Few people need another key, or have a server of their own.
        if (hasOneKey || account.isCustom)
          SliverToBoxAdapter(
            child: AdvancedFold(
              about: [
                if (hasOneKey) words.accountsKeys,
                if (account.isCustom) words.accountsMemory,
              ].join(' · '),
              children: [
                if (hasOneKey) AccountKeys(account: account),
                if (account.isCustom)
                  ContextWindowSection(providerId: account.id),
              ],
            ),
          ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
