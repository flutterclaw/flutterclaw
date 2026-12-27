import 'dart:async';

import 'package:fc_design/fc_design.dart';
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
    // Without any, only a server of one's own may still answer.
    final canRemove =
        keys.length > 1 || account.auth.contains(ProviderAuth.none);
    return FcSection(
      header: words.accountsKeys,
      footer: keys.length > 1 ? words.accountsKeysText : words.accountsKeysOne,
      children: [
        for (final (index, key) in keys.indexed)
          FcRow(
            key: ValueKey(key.id),
            title: words.keyName(key),
            subtitle: key.hasProblem
                ? words.accountsFailing
                : keys.length == 1
                ? null
                : index == 0
                ? words.accountsKeyFirst
                : words.accountsKeyReserve,
            subtitleTone: key.hasProblem ? FcTone.danger : null,
            busy: isBusy(key.id),
            trailing: canRemove
                ? FcIconButton(
                    icon: FcIcon.delete,
                    label: words.accountsKeyRemove(words.keyName(key)),
                    onPressed: () => unawaited(_remove(key)),
                  )
                : null,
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
  String? _refusal;

  @override
  void dispose() {
    _key.dispose();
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
      final ProviderView now;
      try {
        now = await ref
            .read(thisPhoneProvider)
            .accounts
            .connect(account.id, key: text, reserve: true);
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
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _refusal = null),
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

extension on Words {
  /// The name somebody gave it, or its end.
  String keyName(ProviderKey key) {
    final isMasked = RegExp('…|\\.\\.\\.|^[•*]+\$').hasMatch(key.label);
    return key.isSignedIn
        ? accountsProofSignedIn
        : [
            if (!isMasked && key.label.isNotEmpty) revealed(key.label),
            key.keyEnd == null
                ? accountsKeyShort
                : accountsProofKey(key.keyEnd!),
          ].join(' · ');
  }
}
