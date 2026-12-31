import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/name_in_bar.dart';
import '../../app/parts/page_head.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_note.dart';
import 'email_page.dart' show removeEmail;
import 'email_words.dart';

/// One email account: how it is doing, and what can be changed about it.
class EmailAccountPage extends ConsumerWidget {
  const EmailAccountPage({required this.accountId, super.key});

  final String accountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final account = ref
        .watch(thisPhoneProvider)
        .mail
        .all
        .watch(context)
        .where((account) => account.id == accountId)
        .firstOrNull;
    return PhoneGate(
      title: account?.address ?? words.emailTitle,
      child: account == null
          ? FcPage(
              title: words.emailTitle,
              grouped: true,
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: FcEmpty(icon: FcIcon.mail, title: words.emailGone),
                  ),
                ),
              ],
            )
          : _Account(
              key: ValueKey(account.id),
              account: account,
              // From here, because this context outlives the removed account.
              onRemoved: () {
                if (context.mounted) context.leave();
              },
            ),
    );
  }
}

class _Account extends ConsumerStatefulWidget {
  const _Account({required this.account, required this.onRemoved, super.key});

  final MailAccount account;
  final VoidCallback onRemoved;

  @override
  ConsumerState<_Account> createState() => _AccountState();
}

class _AccountState extends ConsumerState<_Account> with Acting, NameInBar {
  MailAccount get _account => widget.account;
  Mail get _mail => ref.read(thisPhoneProvider).mail;

  Future<void> _enterPassword() async {
    final words = context.words;
    final needsOwn = _account.provider?.access == MailAccess.appPassword;
    final entered = await showFcPrompt(
      context,
      title: needsOwn ? words.emailAppPassword : words.emailPassword,
      message: _account.address,
      confirm: words.emailConnect,
      secret: true,
    );
    final password = entered?.trim() ?? '';
    if (password.isEmpty || !mounted) return;
    await act(
      () => _mail.connect(
        MailSignUp(
          address: _account.address,
          password: password,
          name: _account.name,
          imap: _account.imap,
          smtp: _account.smtp,
        ),
      ),
      key: 'password',
      done: words.emailPasswordStored,
      say: (trouble) => words.emailTrouble(trouble, secrets: [password]),
    );
  }

  Future<void> _google() => act(
    () => _mail.signInWithGoogle(name: _account.name),
    key: 'google',
    say: context.words.emailTrouble,
  );

  Future<void> _enterName() async {
    final words = context.words;
    final name = await showFcPrompt(
      context,
      title: words.emailName,
      message: words.emailNameText,
      confirm: words.appSave,
      initial: _account.name,
    );
    if (name == null || !mounted) return;
    await act(() => _mail.rename(_account.id, name), key: 'name');
  }

  Future<void> _check() => act(
    () => _mail.check(_account.id),
    key: 'check',
    done: context.words.emailWorks,
    say: context.words.emailTrouble,
  );

  Future<void> _remove() async {
    if (await removeEmail(context, _mail, _account)) widget.onRemoved();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = _account;
    final fault = account.fault;
    final provider = account.provider;
    final margin = FcWidth.of(context).margin;
    final isWrong = fault != null || !account.hasPassword;
    final isGoogle = account.signsInWithGoogle;
    return FcPage(
      title: inBar(account.address),
      grouped: true,
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            key: headKey,
            nameKey: nameKey,
            art: Mark.letter(
              name: provider?.name ?? account.address,
              size: PageHead.artSize,
            ),
            title: account.address,
            subtitle: provider?.name,
            state: words.emailState(account),
            tone: emailTone(account),
          ),
        ),
        if (fault != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
              child: FcBanner(
                tone: FcTone.danger,
                text: isGoogle && fault.problem == MailProblem.signInRefused
                    ? words.emailGoogleExpired
                    : words.emailFault(fault),
              ),
            ),
          ),
        if (isWrong && provider != null && !isGoogle)
          SliverToBoxAdapter(child: AccessNote(provider)),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              if (isGoogle && _mail.offersGoogle)
                FcButtonRow(
                  label: words.emailGoogleAgain,
                  icon: FcIcon.key,
                  busy: isBusy('google'),
                  onPressed: isBusy('google')
                      ? null
                      : () => unawaited(_google()),
                ),
              if (!isGoogle)
                FcButtonRow(
                  label: words.emailNewPassword,
                  icon: FcIcon.key,
                  busy: isBusy('password'),
                  onPressed: isBusy('password')
                      ? null
                      : () => unawaited(_enterPassword()),
                ),
              if (account.hasPassword)
                FcButtonRow(
                  label: words.emailCheck,
                  icon: FcIcon.retry,
                  busy: isBusy('check'),
                  onPressed: isBusy('check') ? null : () => unawaited(_check()),
                ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            footer: words.emailNameText,
            children: [
              FcRow(
                title: words.emailName,
                value: account.name.isEmpty ? null : account.name,
                busy: isBusy('name'),
                onTap: () => unawaited(_enterName()),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcRow(title: words.emailIncoming, subtitle: '${account.imap}'),
              FcRow(title: words.emailOutgoing, subtitle: '${account.smtp}'),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: words.emailRemove,
                icon: FcIcon.delete,
                destructive: true,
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
