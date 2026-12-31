import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show downloadedProviderId;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/step_header.dart';
import '../../app/services/app_services.dart';
import '../../app/services/open_models.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'account_facts.dart';
import 'built_in_page.dart';
import 'choose_model.dart';

/// The second step for the models that the app runs itself: which one to
/// download, and what to expect of it.
class OpenModelsPage extends ConsumerWidget {
  const OpenModelsPage({required this.onConnected, this.onClose, super.key});

  final ValueChanged<String> onConnected;

  /// Set when this is the first page, which closes instead of going back.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final close = onClose;
    final name =
        ref
            .watch(thisPhoneProvider)
            .accounts
            .all
            .watch(context)
            .where((view) => view.id == downloadedProviderId)
            .firstOrNull
            ?.name ??
        words.accountsOnThisPhone;
    return FcPage(
      title: name,
      grouped: true,
      leading: close == null
          ? null
          : FcBarItem(
              id: 'close',
              label: words.appClose,
              icon: FcIcon.close,
              onPressed: close,
            ),
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            providerId: downloadedProviderId,
            name: name,
            title: name,
            text: words.accountsAboutOpenModels,
          ),
        ),
        SliverToBoxAdapter(child: OpenModelList(onUsed: onConnected)),
        const SliverToBoxAdapter(child: OpenModelTraits()),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class OpenModelTraits extends ConsumerWidget {
  const OpenModelTraits({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => PhoneAiTraits(
    hasTools: true,
    limits: context.words.accountsOpenModelSmallText,
    needsScreen: ref.watch(factsProvider).isAndroid
        ? null
        : context.words.accountsOpenModelsOpen,
  );
}

/// The models this phone can run, each with what can be done with it now.
class OpenModelList extends ConsumerWidget {
  const OpenModelList({this.onUsed, super.key});

  /// Called when the agents have begun to use one, with its provider.
  final ValueChanged<String>? onUsed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final models = ref.watch(openModelsProvider).all.watch(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const PhoneAiWarning(),
        BuiltInChoice(onUsed: onUsed),
        for (final model in models)
          _Model(
            key: ValueKey(model.id),
            model: model,
            footer: model == models.last
                ? context.words.accountsOpenModelsFrom
                : null,
            onUsed: () => onUsed?.call(downloadedProviderId),
          ),
      ],
    );
  }
}

class _Model extends ConsumerStatefulWidget {
  const _Model({
    required this.model,
    required this.footer,
    required this.onUsed,
    super.key,
  });

  final OpenModelView model;
  final String? footer;
  final VoidCallback? onUsed;

  @override
  ConsumerState<_Model> createState() => _ModelState();
}

class _ModelState extends ConsumerState<_Model> with Acting {
  OpenModelPace? _pace;

  OpenModels get _models => ref.read(openModelsProvider);

  ModelRef get _ref => ModelRef(downloadedProviderId, widget.model.id);

  Future<void> _use() => act(() async {
    final phone = ref.read(thisPhoneProvider);
    final isConnected = phone.accounts.all.value.any(
      (account) => account.id == downloadedProviderId && account.isConfigured,
    );
    if (!isConnected) await phone.accounts.connect(downloadedProviderId);
    if (!mounted) return;
    await saveModels(context, phone, (now) => now.using(_ref));
    if (!mounted) return;
    FcHaptics.finished();
    widget.onUsed?.call();
  }, key: 'use');

  Future<void> _measure() => act(() async {
    final pace = await _models.measure(widget.model.id);
    if (!mounted) return;
    setState(() => _pace = pace);
    announceOnApple(context, context.words.pace(pace));
  }, key: 'measure');

  Future<void> _delete() async {
    final words = context.words;
    final isSure = await showFcConfirm(
      context,
      title: words.accountsOpenModelDelete(widget.model.name),
      message: words.accountsOpenModelDeleteText,
      confirm: words.appDelete,
      destructive: true,
    );
    if (!isSure || !mounted) return;
    await act(() => _models.delete(widget.model.id), key: 'delete');
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final model = widget.model;
    final isUsed =
        ref.watch(thisPhoneProvider).accounts.models.watch(context).model ==
        _ref;
    return FcSection(
      footer: widget.footer,
      children: [
        FcRow(
          title: model.name,
          subtitle: [
            model.maker,
            switch (model.id) {
              'qwen3.5-4b' => words.accountsOpenModelBest,
              'qwen3.5-2b' => words.accountsOpenModelFast,
              'gemma-4-e4b' => words.accountsOpenModelLarger,
              _ => words.accountsOpenModelLong,
            },
            words.bytes(model.bytes),
          ].join(' · '),
          icon: FcIcon.model,
        ),
        ...switch (model.state) {
          OpenModelMissing(:final done, :final trouble) => [
            FcButtonRow(
              label: done > 0
                  ? words.accountsOpenModelResume
                  : words.accountsBuiltInDownload,
              icon: FcIcon.download,
              subtitle: switch (trouble) {
                DownloadTrouble.connection =>
                  words.accountsOpenModelNoConnection,
                DownloadTrouble.noSpace => words.accountsOpenModelNoSpace,
                null when done > 0 => words.accountsOpenModelPart(
                  words.percent(done),
                ),
                null => null,
              },
              subtitleTone: trouble == null ? null : FcTone.danger,
              onPressed: () => unawaited(_models.fetch(model.id)),
            ),
            if (done > 0) _deleteRow(words),
          ],
          OpenModelLoading(:final done) => [
            FcRowSurface(
              child: FcProgress(
                value: done,
                label: words.accountsBuiltInDownloadingPart(
                  model.name,
                  words.percent(done),
                ),
              ),
            ),
            FcButtonRow(
              label: words.accountsOpenModelPause,
              icon: FcIcon.close,
              subtitle: words.percent(done),
              onPressed: () => _models.pause(model.id),
            ),
          ],
          OpenModelChecking() => [
            FcRowSurface(
              child: FcProgress(label: words.accountsOpenModelChecking),
            ),
            FcRow(title: words.accountsOpenModelChecking),
          ],
          OpenModelReady() => [
            if (isUsed)
              FcRow(
                title: words.pickModelInUse,
                icon: FcIcon.check,
                iconTone: FcTone.success,
              )
            else
              FcButtonRow(
                label: words.accountsBuiltInUse(model.name),
                icon: FcIcon.check,
                busy: isBusy('use'),
                onPressed: () => unawaited(_use()),
              ),
            FcButtonRow(
              label: words.accountsOpenModelMeasure,
              icon: FcIcon.timer,
              subtitle: switch (_pace) {
                final pace? => words.pace(pace),
                null => null,
              },
              busy: isBusy('measure'),
              onPressed: () => unawaited(_measure()),
            ),
            _deleteRow(words),
          ],
        },
      ],
    );
  }

  Widget _deleteRow(Words words) => FcButtonRow(
    label: words.appDelete,
    icon: FcIcon.delete,
    destructive: true,
    busy: isBusy('delete'),
    onPressed: () => unawaited(_delete()),
  );
}

extension on Words {
  String pace(OpenModelPace pace) => [
    accountsOpenModelPace(
      tokens(pace.tokensPerSecond.round()),
      seconds(pace.first),
    ),
    if (pace.loading > Duration.zero)
      accountsOpenModelLoaded(seconds(pace.loading)),
  ].join(' · ');
}
