import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/mark.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'context_window.dart';
import 'model_words.dart';

/// Builds with what is known about [model], and with null until it is known or
/// when it cannot be had.
class ModelFacts extends ConsumerStatefulWidget {
  const ModelFacts({required this.model, required this.builder, super.key});

  final ModelRef model;
  final Widget Function(BuildContext context, ModelInfo? info) builder;

  @override
  ConsumerState<ModelFacts> createState() => _ModelFactsState();
}

class _ModelFactsState extends ConsumerState<ModelFacts> {
  Future<ModelInfo?>? _info;

  /// What [_info] was asked for: the model, how many models its company had,
  /// and the memory the user has set for them. The list often comes a moment
  /// after the account.
  (ModelRef, int, int?)? _about;

  Future<ModelInfo?> _load() async {
    final model = widget.model;
    try {
      final all = await ref
          .read(thisPhoneProvider)
          .accounts
          .modelsOf(model.provider);
      return all.where((info) => info.ref == model).firstOrNull;
    } on Exception {
      // The id alone is shown then, which is enough to choose by.
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref
        .watch(thisPhoneProvider)
        .accounts
        .all
        .watch(context)
        .where((view) => view.id == widget.model.provider)
        .firstOrNull;
    final settings = ref.watch(thisPhoneProvider).settings;
    settings.all.watch(context);
    final about = (
      widget.model,
      account?.modelCount ?? 0,
      contextWindowOf(settings, widget.model.provider),
    );
    if (about != _about) {
      _about = about;
      _info = _load();
    }
    return FutureBuilder(
      future: _info,
      builder: (context, snapshot) {
        final info = snapshot.data;
        return widget.builder(context, info?.ref == widget.model ? info : null);
      },
    );
  }
}

/// The name of the company of [model], as this phone knows it.
String companyName(BuildContext context, WidgetRef ref, String providerId) {
  final all = ref.watch(thisPhoneProvider).accounts.all.watch(context);
  return all.where((view) => view.id == providerId).firstOrNull?.name ??
      providerId;
}

/// The model agents use, large. The one row of its group.
class ModelCard extends ConsumerWidget {
  const ModelCard({required this.model, this.onTap, super.key});

  final ModelRef model;

  /// Chooses another one.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final company = companyName(context, ref, model.provider);
    final colors = context.colors;
    final type = context.type;
    final words = context.words;
    final secondary = type.callout.copyWith(color: colors.textSecondary);
    return MergeSemantics(
      child: Semantics(
        button: onTap != null,
        onTap: onTap,
        onTapHint: onTap == null ? null : words.accountsChangeModel,
        child: FcRowSurface(
          padding: const EdgeInsets.all(FcSpace.x4),
          onTap: onTap,
          child: ModelFacts(
            model: model,
            builder: (context, info) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Mark.provider(
                      model.provider,
                      name: company,
                      size: FcSpace.x8,
                    ),
                    const SizedBox(width: FcSpace.x3),
                    Expanded(child: WholeWords(company, style: secondary)),
                    if (onTap != null)
                      FcIconView(
                        FcIcon.unfold,
                        size: arrowSize(context, material: FcSpace.x5),
                        color: colors.textSecondary,
                      ),
                  ],
                ),
                const SizedBox(height: FcSpace.x3),
                WholeWords(
                  words.modelTitle(model, info),
                  style: type.title.copyWith(color: colors.text),
                ),
                if (info == null ? null : words.modelFacts(info)
                    case final facts?) ...[
                  const SizedBox(height: FcSpace.x1),
                  WholeWords(
                    facts,
                    style: type.footnote.copyWith(color: colors.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
