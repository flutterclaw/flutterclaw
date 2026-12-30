import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show bedrockRegionOf;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'browser_sign_in.dart';
import 'companies.dart';
import 'key_check.dart';
import 'key_steps.dart';
import 'key_words.dart';
import 'sign_in_waiting.dart';

/// The second step for a company: sign in, or paste a key.
class CompanyPage extends ConsumerStatefulWidget {
  const CompanyPage({
    required this.providerId,
    required this.onConnected,
    this.isFirstAccount = false,
    this.onClose,
    super.key,
  });

  final String providerId;
  final ValueChanged<String> onConnected;

  /// Nothing else is connected. Where a sign-in will do, the way with a key is
  /// then folded away, so that there is one thing to do.
  final bool isFirstAccount;

  /// Set when this is the first page, which closes instead of going back.
  final VoidCallback? onClose;

  @override
  ConsumerState<CompanyPage> createState() => _CompanyPageState();
}

class _CompanyPageState extends ConsumerState<CompanyPage> with Acting {
  final _key = TextEditingController();
  final _region = TextEditingController();
  final _signIn = BrowserSignIn();

  /// The user wants the key although there is an easier way.
  bool _wantsKey = false;

  /// Why the company did not take [_refused].
  Trouble? _trouble;
  String _refused = '';

  Accounts get _accounts => ref.read(thisPhoneProvider).accounts;

  @override
  void initState() {
    super.initState();
    _key.addListener(_onTyped);
    _region.addListener(_onTyped);
    _signIn.addListener(_onSignIn);
  }

  @override
  void dispose() {
    _key.dispose();
    _region.dispose();
    _signIn.dispose();
    super.dispose();
  }

  void _onTyped() => setState(() {
    if (_key.text.trim() != _refused) _trouble = null;
  });

  void _onSignIn() {
    if (_signIn.value case SignInSucceeded(:final providerId)) {
      FcHaptics.finished();
      widget.onConnected(providerId);
    } else {
      setState(() {});
    }
    if (_signIn.value case SignInDidNotWork(:final trouble)) {
      FcHaptics.failed();
      announceOnApple(
        context,
        context.words
            .signInRefusal(
              trouble,
              _sides(_accounts.all.value).signIn?.name ?? '',
            )
            .text,
      );
    }
  }

  /// The company that is signed in to and the one a key is for. They differ
  /// only where a ChatGPT plan and OpenAI share this page.
  ({ProviderView? signIn, ProviderView? byKey}) _sides(List<ProviderView> all) {
    final own = all.where((view) => view.id == widget.providerId).firstOrNull;
    final pair = planAndKeyOf(all);
    return own != null && (own.id == pair?.plan.id || own.id == pair?.byKey.id)
        ? (signIn: pair?.plan, byKey: pair?.byKey)
        : (signIn: own, byKey: own);
  }

  /// Not for an address of the user's own, which the choice would replace.
  bool _asksRegion(ProviderView company) =>
      companyOf(company.id).isAws && bedrockRegionOf(company.baseUrl) != null;

  Future<void> _connect() async {
    final text = _key.text.trim();
    final company = _sides(_accounts.all.value).byKey;
    if (isBusy() || company == null || !mayBeKey(company, text)) return;
    final asks = _asksRegion(company);
    if (asks && !isGoodRegion(_region)) return;
    setState(() => _trouble = null);
    await act(() async {
      try {
        await _accounts.connect(
          company.id,
          key: text,
          region: asks ? typedRegion(_region) : null,
        );
      } on Trouble catch (trouble) {
        // Said below the field, where it can be put right.
        if (!mounted) return;
        FcHaptics.failed();
        setState(() {
          _trouble = trouble;
          _refused = text;
        });
        return;
      }
      if (!mounted) return;
      _key.clear();
      FcHaptics.finished();
      widget.onConnected(company.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final (signIn: company, :byKey) = _sides(
      ref.watch(thisPhoneProvider).accounts.all.watch(context),
    );
    final close = widget.onClose;
    final leading = close == null
        ? null
        : FcBarItem(
            id: 'close',
            label: words.appClose,
            icon: FcIcon.close,
            onPressed: close,
          );
    if (company == null || byKey == null) {
      return FcPage(
        title: words.accountsAdd,
        grouped: true,
        leading: leading,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: FcEmpty(title: words.accountsGone)),
          ),
        ],
      );
    }
    final signsIn = canSignIn(company);
    final takesKey = byKey.auth.contains(ProviderAuth.apiKey);
    final waiting = _signIn.isUnderWay;
    final typed = _key.text.trim().isNotEmpty;
    final isFolded = widget.isFirstAccount && signsIn && takesKey && !_wantsKey;
    final refusal = switch (_trouble) {
      null => null,
      final trouble => words.keyRefusal(trouble, byKey.name, key: _refused),
    };
    return FcPage(
      title: company.name,
      grouped: true,
      leading: leading,
      bottom: takesKey && !waiting && (typed || !signsIn)
          ? BottomAction(
              trouble: refusal == null || refusal.isAboutKey
                  ? null
                  : _textOf(refusal, byKey.name),
              child: FcButton(
                label: words.accountsConnect,
                size: FcButtonSize.large,
                expand: true,
                busy: isBusy(),
                onPressed:
                    mayBeKey(byKey, _key.text) &&
                        (!_asksRegion(byKey) || isGoodRegion(_region))
                    ? () => unawaited(_connect())
                    : null,
              ),
            )
          : null,
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            providerId: company.id,
            name: company.name,
            title: words.accountsConnectCompany(signInNameOf(company)),
            text: words.companySummary(company),
          ),
        ),
        if (waiting)
          SliverToBoxAdapter(
            child: SignInWaitingView(
              progress: _signIn.value,
              company: company.name,
              onCancel: _signIn.cancel,
            ),
          )
        else ...[
          // OpenAI reads the chats of either way of its shared page.
          SliverToBoxAdapter(child: _WhatIsSent(byKey.name)),
          if (_signIn.value case SignInDidNotWork(:final trouble))
            SliverToBoxAdapter(
              child: Inset(
                top: FcSpace.x4,
                child: FcBanner(
                  tone: FcTone.danger,
                  text: _textOf(
                    words.signInRefusal(trouble, company.name),
                    company.name,
                  ),
                ),
              ),
            ),
          if (signsIn)
            SliverToBoxAdapter(
              child: _SignIn(
                company: company,
                isMain: !typed,
                // Where a key can be had as well, its steps say what it costs.
                cost: takesKey && byKey.id == company.id && !isFolded
                    ? null
                    : words.companyCost(company.id, company.name),
                onPressed: isBusy()
                    ? null
                    : () => _signIn.start(_accounts.signIn(company.id)),
              ),
            ),
          if (isFolded)
            SliverToBoxAdapter(
              child: Inset(
                top: FcSpace.x6,
                child: Center(
                  child: FcButton(
                    label: words.accountsKeyInstead,
                    kind: FcButtonKind.plain,
                    onPressed: () => setState(() => _wantsKey = true),
                  ),
                ),
              ),
            )
          else if (takesKey && signsIn)
            SliverToBoxAdapter(child: _Or(words.accountsOrKey)),
          if (takesKey && !isFolded)
            SliverToBoxAdapter(
              child: KeySteps(
                company: byKey,
                controller: _key,
                problem: words.keyProblem(checkKey(byKey, _key.text), byKey),
                refusal: refusal?.isAboutKey ?? false ? refusal : null,
                onSubmitted: () => unawaited(_connect()),
                region: _asksRegion(byKey) ? _region : null,
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x6)),
        ],
      ],
    );
  }

  String _textOf(Refusal refusal, String company) => [
    refusal.text,
    if (refusal.quote case final quote?)
      context.words.accountsCompanySays(company, quote),
  ].join('\n');
}

/// Who gets to read the chats. Whoever connects agrees to it, so it stands above
/// the buttons.
class _WhatIsSent extends StatelessWidget {
  const _WhatIsSent(this.company);

  final String company;

  @override
  Widget build(BuildContext context) => Inset(
    top: FcSpace.x3,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        child: FcBalancedText(
          context.words.settingsPrivacyCompanyNamed(company),
          style: context.type.footnote.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ),
    ),
  );
}

/// The way without a key.
class _SignIn extends StatelessWidget {
  const _SignIn({
    required this.company,
    required this.isMain,
    required this.onPressed,
    this.cost,
  });

  final ProviderView company;

  /// Nothing was typed into the field of the key.
  final bool isMain;
  final VoidCallback? onPressed;

  /// Who pays what, where nothing below says it.
  final String? cost;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return Inset(
      top: FcSpace.x6,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FcButton(
                label: words.accountsSignInWith(signInNameOf(company)),
                size: FcButtonSize.large,
                kind: isMain ? FcButtonKind.primary : FcButtonKind.secondary,
                expand: true,
                onPressed: onPressed,
              ),
              const SizedBox(height: FcSpace.x2),
              WholeWords(
                [words.accountsSignInText, ?cost].join('\n'),
                textAlign: TextAlign.center,
                style: context.type.footnote.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Begins the other way of connecting.
class _Or extends StatelessWidget {
  const _Or(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Inset(
    top: FcSpace.x8,
    child: Semantics(
      header: true,
      child: WholeWords(
        text,
        textAlign: TextAlign.center,
        style: context.type.callout.copyWith(
          color: context.colors.textSecondary,
        ),
      ),
    ),
  );
}
