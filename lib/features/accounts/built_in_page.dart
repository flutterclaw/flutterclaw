import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show phoneProviderId;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../app/services/built_in_ai.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'choose_model.dart';

/// The second step for the AI that is built into the phone: what it is good for,
/// and what is missing until it works.
class BuiltInPage extends ConsumerStatefulWidget {
  const BuiltInPage({required this.onConnected, this.onClose, super.key});

  final ValueChanged<String> onConnected;

  /// Set when this is the first page, which closes instead of going back.
  final VoidCallback? onClose;

  @override
  ConsumerState<BuiltInPage> createState() => _BuiltInPageState();
}

class _BuiltInPageState extends ConsumerState<BuiltInPage> with Acting {
  @override
  void initState() {
    super.initState();
    unawaited(ref.read(builtInProvider).review());
  }

  Future<void> _connect() => act(() async {
    await ref.read(thisPhoneProvider).accounts.connect(phoneProviderId);
    if (!mounted) return;
    FcHaptics.finished();
    widget.onConnected(phoneProviderId);
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final model = ref.watch(builtInProvider).model.watch(context);
    final close = widget.onClose;
    final leading = close == null
        ? null
        : FcBarItem(
            id: 'close',
            label: words.appClose,
            icon: FcIcon.close,
            onPressed: close,
          );
    if (model == null) {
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
    final isReady = model.readiness == PhoneModelReadiness.ready;
    return FcPage(
      title: model.name,
      grouped: true,
      leading: leading,
      bottom: isReady
          ? BottomAction(
              child: FcButton(
                label: words.accountsBuiltInUse(model.name),
                size: FcButtonSize.large,
                expand: true,
                busy: isBusy(),
                onPressed: () => unawaited(_connect()),
              ),
            )
          : null,
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            providerId: phoneProviderId,
            name: model.name,
            title: model.name,
            text: words.accountsAboutBuiltIn,
          ),
        ),
        const SliverToBoxAdapter(child: PhoneAiWarning()),
        if (!isReady) const SliverToBoxAdapter(child: BuiltInSetup()),
        const SliverToBoxAdapter(child: BuiltInTraits()),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

/// The AI of the phone among the models that can be downloaded: the one that
/// needs no download. Empty on a phone without one.
class BuiltInChoice extends ConsumerStatefulWidget {
  const BuiltInChoice({this.onUsed, super.key});

  /// Called when the agents have begun to use it, with its provider.
  final ValueChanged<String>? onUsed;

  @override
  ConsumerState<BuiltInChoice> createState() => _BuiltInChoiceState();
}

class _BuiltInChoiceState extends ConsumerState<BuiltInChoice> with Acting {
  Future<void> _use(String model) => act(() async {
    final phone = ref.read(thisPhoneProvider);
    final isConnected = phone.accounts.all.value.any(
      (account) => account.id == phoneProviderId && account.isConfigured,
    );
    if (!isConnected) await phone.accounts.connect(phoneProviderId);
    if (!mounted) return;
    await saveModels(
      context,
      phone,
      (now) => now.using(ModelRef(phoneProviderId, model)),
    );
    if (!mounted) return;
    FcHaptics.finished();
    widget.onUsed?.call(phoneProviderId);
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final model = ref.watch(builtInProvider).model.watch(context);
    if (model == null) return const SizedBox.shrink();
    final isReady = model.readiness == PhoneModelReadiness.ready;
    final isUsed =
        ref.watch(thisPhoneProvider).accounts.models.watch(context).model ==
        ModelRef(phoneProviderId, model.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FcSection(
          footer: ref.watch(factsProvider).isAndroid
              ? words.accountsBuiltInOpenText
              : null,
          children: [
            FcRow(
              title: model.name,
              subtitle: [
                words.accountsAboutBuiltIn,
                if (isReady && !model.takesTools)
                  words.accountsBuiltInNoToolsText,
              ].join(' '),
              icon: FcIcon.phone,
            ),
            if (isUsed && isReady)
              FcRow(
                title: words.pickModelInUse,
                icon: FcIcon.check,
                iconTone: FcTone.success,
              )
            else if (isReady)
              FcButtonRow(
                label: words.accountsBuiltInUse(model.name),
                icon: FcIcon.check,
                busy: isBusy(),
                onPressed: () => unawaited(_use(model.id)),
              ),
          ],
        ),
        if (!isReady) const BuiltInSetup(),
      ],
    );
  }
}

/// What the user does until the AI of the phone can answer. Empty once it can.
class BuiltInSetup extends ConsumerStatefulWidget {
  const BuiltInSetup({super.key});

  @override
  ConsumerState<BuiltInSetup> createState() => _BuiltInSetupState();
}

class _BuiltInSetupState extends ConsumerState<BuiltInSetup> with Acting {
  BuiltInAi get _ai => ref.read(builtInProvider);

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final model = ref.watch(builtInProvider).model.watch(context);
    final download = ref.watch(builtInProvider).download.watch(context);
    if (model == null || model.readiness == PhoneModelReadiness.ready) {
      return const SizedBox.shrink();
    }
    final isMissing = model.readiness == PhoneModelReadiness.missing;
    return Inset(
      top: FcSpace.x5,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FcSpace.form),
          child: FcCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: download == null
                  ? [
                      WholeWords(
                        switch (model.readiness) {
                          PhoneModelReadiness.off =>
                            context.fc.isApple
                                ? words.accountsBuiltInOffApple
                                : words.accountsBuiltInOff,
                          PhoneModelReadiness.missing =>
                            words.accountsBuiltInMissing,
                          _ => words.accountsBuiltInLoading,
                        },
                        style: context.type.body.copyWith(
                          color: context.colors.text,
                        ),
                      ),
                      const SizedBox(height: FcSpace.x3),
                      FcButton(
                        label: isMissing
                            ? words.accountsBuiltInDownload
                            : words.accountsCheck,
                        icon: isMissing ? FcIcon.download : FcIcon.retry,
                        kind: isMissing
                            ? FcButtonKind.primary
                            : FcButtonKind.secondary,
                        busy: isBusy(),
                        onPressed: () => unawaited(
                          act(isMissing ? _ai.install : _ai.review),
                        ),
                      ),
                    ]
                  : _progress(words, model.name, download.done),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _progress(Words words, String name, double? done) => [
    WholeWords(
      done == null
          ? words.accountsBuiltInDownloading(name)
          : words.accountsBuiltInDownloadingPart(name, words.percent(done)),
      style: context.type.headline.copyWith(color: context.colors.text),
    ),
    const SizedBox(height: FcSpace.x3),
    FcProgress(value: done, label: words.accountsBuiltInDownloading(name)),
    const SizedBox(height: FcSpace.x3),
    WholeWords(
      words.accountsBuiltInLoading,
      style: context.type.footnote.copyWith(
        color: context.colors.textSecondary,
      ),
    ),
  ];
}

/// What the AI of the phone can do and what it cannot, before somebody relies on
/// it.
class BuiltInTraits extends ConsumerWidget {
  const BuiltInTraits({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final model = ref.watch(builtInProvider).model.watch(context);
    // Before the model is here, nobody knows whether this version has tools.
    final hasTools = switch (model) {
      PhoneModelState(readiness: PhoneModelReadiness.ready) => model.takesTools,
      _ => null,
    };
    return PhoneAiTraits(
      hasTools: hasTools,
      needsScreen: ref.watch(factsProvider).isAndroid
          ? words.accountsBuiltInOpenText
          : null,
    );
  }
}

/// Said before somebody relies on an AI that works on the phone.
class PhoneAiWarning extends StatelessWidget {
  const PhoneAiWarning({super.key});

  @override
  Widget build(BuildContext context) => Inset(
    top: FcSpace.x4,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: FcSpace.form),
        child: FcBanner(
          tone: FcTone.info,
          text: context.words.accountsPhoneExperimental,
        ),
      ),
    ),
  );
}

/// What can be expected of any AI that works on the phone.
class PhoneAiTraits extends StatelessWidget {
  const PhoneAiTraits({
    required this.hasTools,
    this.needsScreen,
    this.limits,
    super.key,
  });

  /// What it does less well, when not what a built-in one does.
  final String? limits;

  /// Null while nobody knows.
  final bool? hasTools;

  /// Why it only answers while the app is on the screen. Null when it always
  /// does.
  final String? needsScreen;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcSection(
      header: words.accountsBuiltInExpect,
      children: [
        FcRow(
          icon: FcIcon.phone,
          title: words.accountsBuiltInPrivate,
          subtitle: words.accountsBuiltInPrivateText,
        ),
        FcRow(
          icon: FcIcon.model,
          title: words.accountsBuiltInSmall,
          subtitle: limits ?? words.accountsBuiltInSmallText,
        ),
        if (hasTools case final hasTools?)
          FcRow(
            icon: FcIcon.tool,
            title: hasTools
                ? words.accountsBuiltInTools
                : words.accountsBuiltInNoTools,
            subtitle: hasTools
                ? words.accountsBuiltInToolsText
                : words.accountsBuiltInNoToolsText,
          ),
        if (needsScreen case final reason?)
          FcRow(
            icon: FcIcon.screen,
            title: words.accountsBuiltInOpen,
            subtitle: reason,
          ),
      ],
    );
  }
}
