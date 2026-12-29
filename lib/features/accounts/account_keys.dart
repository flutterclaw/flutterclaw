import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show LlmFailure;
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'key_check.dart';
import 'key_words.dart';

/// The keys of an account in the order they are used, each with its way out,
/// and the way to one more.
class AccountKeys extends ConsumerStatefulWidget {
  const AccountKeys({required this.account, super.key});

  final ProviderView account;

  @override
  ConsumerState<AccountKeys> createState() => _AccountKeysState();
}

class _AccountKeysState extends ConsumerState<AccountKeys> with Acting {
  Future<void> _remove(ProviderKey key) async {
    final words = context.words;
    final account = widget.account;
    final sure = await showFcConfirm(
      context,
      title: words.accountsKeyRemoveTitle,
      message: words.accountsKeyRemoveText(words.keyName(key), account.name),
      confirm: words.appRemove,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await act(
      () => ref.read(thisPhoneProvider).accounts.removeKey(account.id, key.id),
      key: key.id,
    );
  }

  Future<void> _change(ProviderKey key, {String? name, bool? isPaused}) => act(
    () => ref
        .read(thisPhoneProvider)
        .accounts
        .changeKey(widget.account.id, key.id, name: name, isPaused: isPaused),
    key: key.id,
  );

  Future<void> _rename(ProviderKey key) async {
    final words = context.words;
    final name = await showFcPrompt(
      context,
      title: words.appRename,
      message: words.accountsKeyNameWhy,
      confirm: words.appSave,
      initial: key.givenName,
      hint: words.accountsKeyNameHint,
    );
    if (name == null || !mounted) return;
    await _change(key, name: name);
  }

  List<FcAction> _actions(ProviderKey key, {required bool isNeeded}) {
    final words = context.words;
    return [
      if (!key.isSignedIn)
        FcAction(
          label: words.appRename,
          icon: FcIcon.edit,
          onSelected: () => unawaited(_rename(key)),
        ),
      if (key.isPaused)
        FcAction(
          label: words.accountsKeyResume,
          icon: FcIcon.play,
          onSelected: () => unawaited(_change(key, isPaused: false)),
        )
      else if (!isNeeded)
        FcAction(
          label: words.accountsKeyPause,
          icon: FcIcon.pause,
          onSelected: () => unawaited(_change(key, isPaused: true)),
        ),
      if (!isNeeded)
        FcAction(
          label: words.accountsKeyRemove(words.keyName(key)),
          icon: FcIcon.delete,
          destructive: true,
          onSelected: () => unawaited(_remove(key)),
        ),
    ];
  }

  Future<void> _add() => showFcSheet<void>(
    context,
    title: context.words.accountsKeyAdd,
    initial: 0.9,
    builder: (context) => _AddKey(account: widget.account),
  );

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    final keys = account.keys;
    final inUse = [
      for (final key in keys)
        if (!key.isPaused) key,
    ];
    final when = When.of(context);
    // Without any, only a server of one's own may still answer.
    bool isNeeded(ProviderKey key) =>
        !account.auth.contains(ProviderAuth.none) &&
        inUse.length == 1 &&
        inUse.single == key;
    return FcSection(
      header: words.accountsKeys,
      footer: keys.length > 1 ? words.accountsKeysText : words.accountsKeysOne,
      children: [
        for (final key in keys)
          FcRow(
            key: ValueKey(key.id),
            title: words.keyName(key),
            subtitle: key.isPaused
                ? words.accountsKeyPaused
                : words.resting(key, when) ??
                      (key.hasProblem
                          ? words.accountsFailing
                          : keys.length == 1
                          ? null
                          : key == inUse.first
                          ? words.accountsKeyFirst
                          : words.accountsKeyReserve),
            subtitleTone: key.hasProblem && !key.isPaused
                ? FcTone.danger
                : null,
            busy: isBusy(key.id),
            trailing: switch (_actions(key, isNeeded: isNeeded(key))) {
              [] => null,
              final actions => FcMenu(
                actions: actions,
                builder: (context, open) => FcIconButton(
                  icon: FcIcon.more,
                  label: words.accountsKeyMore(words.keyName(key)),
                  onPressed: open,
                ),
              ),
            },
          ),
        FcButtonRow(
          label: words.accountsKeyAdd,
          icon: FcIcon.add,
          onPressed: () => unawaited(_add()),
        ),
      ],
    );
  }
}

class _AddKey extends ConsumerStatefulWidget {
  const _AddKey({required this.account});

  final ProviderView account;

  @override
  ConsumerState<_AddKey> createState() => _AddKeyState();
}

class _AddKeyState extends ConsumerState<_AddKey> with Acting {
  final _key = TextEditingController();
  final _name = TextEditingController();
  String? _refusal;

  @override
  void dispose() {
    _key.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _isReady => widget.account.isCustom
      ? _key.text.trim().isNotEmpty
      : mayBeKey(widget.account, _key.text);

  Future<void> _add() async {
    if (!_isReady || isBusy()) return;
    final text = _key.text.trim();
    final account = widget.account;
    await act(() async {
      final accounts = ref.read(thisPhoneProvider).accounts;
      final ProviderView now;
      try {
        now = await accounts.connect(account.id, key: text, reserve: true);
      } on Trouble catch (trouble) {
        if (!mounted) return;
        FcHaptics.failed();
        final words = context.words;
        final refusal = words.keyRefusal(trouble, account.name, key: text);
        setState(
          () => _refusal = [
            refusal.text,
            if (refusal.quote case final quote?)
              words.accountsCompanySays(account.name, quote),
          ].join('\n'),
        );
        return;
      }
      if (!mounted) return;
      if (now.keys.length == account.keys.length) {
        setState(() => _refusal = context.words.accountsKeyThere);
        return;
      }
      final name = _name.text.trim();
      if (name.isNotEmpty) {
        await accounts.changeKey(account.id, now.keys.last.id, name: name);
        if (!mounted) return;
      }
      _key.clear();
      FcHaptics.finished();
      showFcNotice(context, context.words.accountsKeyAdded);
      Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final account = widget.account;
    return ListView(
      shrinkWrap: true,
      children: [
        FcSection(
          footer: [
            words.accountsKeysOne,
            words.accountsKeyStays(account.name),
          ].join('\n'),
          children: [
            FcFieldRow(
              label: words.accountsKeyLabel,
              controller: _key,
              hint: account.keyHint,
              error:
                  _refusal ??
                  (account.isCustom
                      ? null
                      : words.keyProblem(
                          checkKey(account, _key.text),
                          account,
                        )),
              secret: true,
              pasteButton: true,
              autocorrect: false,
              autofocus: true,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() => _refusal = null),
            ),
            FcFieldRow(
              label: words.accountsKeyName,
              controller: _name,
              hint: words.accountsKeyNameHint,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => unawaited(_add()),
            ),
          ],
        ),
        BottomAction(
          child: FcButton(
            label: words.accountsKeyAdd,
            size: FcButtonSize.large,
            expand: true,
            busy: isBusy(),
            onPressed: _isReady ? () => unawaited(_add()) : null,
          ),
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}

extension on ProviderKey {
  /// Null when nobody gave it one: the label is then the key with its middle
  /// hidden.
  String? get givenName =>
      isSignedIn ||
          label.isEmpty ||
          RegExp('…|\\.\\.\\.|^[•*]+\$').hasMatch(label)
      ? null
      : label;
}

extension on Words {
  /// Why [key] is not used at the moment, and until when. Null when it is.
  String? resting(ProviderKey key, When when) {
    final rest = key.rest;
    final time = rest == null ? null : when.later(rest.until);
    if (time == null) return null;
    return switch (rest!.failure) {
      LlmFailure.auth ||
      LlmFailure.authPermanent ||
      LlmFailure.keyRestricted => accountsKeyRestsRefused(time),
      LlmFailure.billing => accountsKeyRestsCredit(time),
      LlmFailure.rateLimit ||
      LlmFailure.upstreamRateLimit => accountsKeyRestsLimit(time),
      _ => accountsKeyRestsOther(time),
    };
  }

  /// The name somebody gave it, or its end.
  String keyName(ProviderKey key) {
    return key.isSignedIn
        ? accountsProofSignedIn
        : [
            if (key.givenName case final name?) revealed(name),
            key.keyEnd == null
                ? accountsKeyShort
                : accountsProofKey(key.keyEnd!),
          ].join(' · ');
  }
}
