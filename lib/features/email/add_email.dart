import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextCapitalization, TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'access_note.dart';
import 'email_words.dart';
import 'server_fields.dart';

/// Asks for an email account, tries it and opens its page.
Future<void> addEmail(BuildContext context) async {
  final added = await showFcSheet<String>(
    context,
    title: context.words.emailAdd,
    initial: 0.9,
    builder: (context) => const _AddEmail(),
  );
  if (added != null && context.mounted) context.open(EmailAccountSpot(added));
}

class _AddEmail extends ConsumerStatefulWidget {
  const _AddEmail();

  @override
  ConsumerState<_AddEmail> createState() => _AddEmailState();
}

class _AddEmailState extends ConsumerState<_AddEmail> with Acting {
  final _address = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _servers = ServerFieldsController();
  bool _isByHand = false;
  Trouble? _trouble;

  /// The password that was sent when [_trouble] came.
  String _sent = '';

  @override
  void dispose() {
    _address.dispose();
    _password.dispose();
    _name.dispose();
    _servers.dispose();
    super.dispose();
  }

  void _onTyped([String? _]) => setState(() => _trouble = null);

  String get _typed => _address.text.trim();
  bool get _isAddress => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_typed);

  /// The service of the address, or of the servers that were entered.
  MailProvider? get _provider =>
      (_isAddress ? providerOf(_typed) : null) ??
      (_isByHand ? providerAt(_servers.imap?.host ?? '') : null);

  /// Whether nobody gets in, whatever is entered.
  bool get _isClosed => switch (_provider?.access) {
    MailAccess.ownSignIn || MailAccess.none => true,
    MailAccess.password || MailAccess.appPassword || null => false,
  };

  bool get _isReady =>
      _isAddress &&
      !_isClosed &&
      _password.text.trim().isNotEmpty &&
      (!_isByHand || _servers.isComplete);

  void _byHand(bool value) {
    if (value) _servers.suggest(_typed);
    setState(() {
      _isByHand = value;
      _trouble = null;
    });
  }

  Future<void> _google() => act(key: 'google', () async {
    setState(() => _trouble = null);
    final MailAccount? account;
    try {
      account = await ref
          .read(thisPhoneProvider)
          .mail
          .signInWithGoogle(name: _name.text.trim());
    } on Trouble catch (trouble) {
      if (!mounted) return;
      FcHaptics.failed();
      setState(() {
        _trouble = trouble;
        _sent = '';
      });
      return;
    }
    if (mounted && account != null) Navigator.pop(context, account.id);
  });

  Future<void> _connect() async {
    if (!_isReady || isBusy()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final password = _password.text;
    setState(() => _trouble = null);
    await act(() async {
      final MailAccount account;
      try {
        account = await ref
            .read(thisPhoneProvider)
            .mail
            .connect(
              MailSignUp(
                address: _typed,
                password: password,
                name: _name.text.trim(),
                imap: _isByHand ? _servers.imap : null,
                smtp: _isByHand ? _servers.smtp : null,
                user: _isByHand ? _servers.userOrNull : null,
              ),
            );
      } on Trouble catch (trouble) {
        if (!mounted) return;
        FcHaptics.failed();
        final fault = trouble.mailFault;
        final knowsNoServer =
            fault?.problem == MailProblem.notFound && fault?.host == null;
        if (knowsNoServer) _servers.suggest(_typed);
        setState(() {
          _trouble = trouble;
          _sent = password;
          _isByHand = _isByHand || knowsNoServer;
        });
        return;
      }
      if (!mounted) return;
      _password.clear();
      Navigator.pop(context, account.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final provider = _provider;
    final trouble = _trouble;
    // Also while the address is still to be typed.
    final offersGoogle =
        ref.read(thisPhoneProvider).mail.offersGoogle &&
        (provider == null || provider.id == 'gmail');
    return ListView(
      shrinkWrap: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (offersGoogle)
          FcSection(
            footer: words.emailGoogleText,
            children: [
              FcButtonRow(
                label: words.emailGoogle,
                icon: FcIcon.mail,
                busy: isBusy('google'),
                onPressed: isBusy('google') ? null : () => unawaited(_google()),
              ),
            ],
          ),
        FcSection(
          footer: switch (provider?.access) {
            MailAccess.ownSignIn => words.emailMicrosoft,
            MailAccess.none => words.emailClosed(provider!.name),
            _ => null,
          },
          children: [
            FcFieldRow(
              label: words.emailAddress,
              controller: _address,
              hint: 'you@example.com',
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              autofocus: true,
              onChanged: _onTyped,
            ),
          ],
        ),
        if (!_isClosed) ...[
          if (provider != null) AccessNote(provider),
          FcSection(
            footer: words.emailNameText,
            children: [
              FcFieldRow(
                label: provider?.access == MailAccess.appPassword
                    ? words.emailAppPassword
                    : words.emailPassword,
                controller: _password,
                secret: true,
                pasteButton: true,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onChanged: _onTyped,
                onSubmitted: (_) => unawaited(_connect()),
              ),
              FcFieldRow(
                label: words.emailName,
                controller: _name,
                hint: words.emailNameHint,
                autofillHints: const [AutofillHints.name],
                textCapitalization: TextCapitalization.words,
                onChanged: _onTyped,
              ),
            ],
          ),
          // Of the services everybody knows nobody has to.
          if (provider == null || _isByHand)
            FcSection(
              footer: _isByHand
                  ? words.emailServersText
                  : words.emailByHandText,
              children: [
                FcSwitchRow(
                  title: words.emailByHand,
                  value: _isByHand,
                  onChanged: _byHand,
                ),
                if (_isByHand)
                  ...serverFields(words, _servers, onChanged: _onTyped),
              ],
            ),
        ],
        BottomAction(
          trouble: trouble == null
              ? null
              : words.emailTrouble(trouble, secrets: [_sent]),
          child: FcButton(
            label: words.emailConnect,
            size: FcButtonSize.large,
            expand: true,
            busy: isBusy(),
            onPressed: _isReady ? () => unawaited(_connect()) : null,
          ),
        ),
        SizedBox(height: MediaQuery.paddingOf(context).bottom),
      ],
    );
  }
}
