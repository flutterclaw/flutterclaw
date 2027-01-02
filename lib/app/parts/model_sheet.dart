import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show nearestEffort;
import 'package:flutter/widgets.dart';

import '../../words/words.dart';
import '../navigation/app_navigator.dart';
import '../services/app_services.dart';
import '../state/live_watch.dart';
import 'models/effort_row.dart';
import 'models/live_lists.dart';
import 'models/model_browser.dart';
import 'models/model_consent.dart';
import 'models/recent_models.dart';

export 'models/effort_row.dart' show EffortWords, effortsOf;
export 'models/typed_models.dart';

/// Lets the user choose one of the models of [machine], and how hard it thinks.
///
/// [modelId] is the one in use: null for the usual one, empty when there is none,
/// as for one more that takes over. [provider] is its account, where that is
/// known: several can have the same model. A tap on a model is passed to
/// [onModel] and closes the sheet; a tap on an effort is passed to [onEffort]
/// and does not.
///
/// With [asksAgain] the lists are asked for in any case: something in them may
/// just have turned out to be wrong.
///
/// Before a model that trains on chats it asks, unless the [machineAsks].
Future<void> showModelSheet(
  BuildContext context, {
  required Machine machine,
  required String? modelId,
  required ValueChanged<ModelOption> onModel,
  String? provider,
  String? agentId,
  String? effort,
  ValueChanged<String>? onEffort,
  VoidCallback? onUsual,
  bool asksAgain = false,
  bool machineAsks = false,
}) => showFcSheet(
  context,
  title: context.words.pickModel,
  initial: 0.8,
  builder: (context) => _ModelSheet(
    machine: machine,
    modelId: modelId,
    provider: provider,
    agentId: agentId,
    asksAgain: asksAgain,
    machineAsks: machineAsks,
    onModel: onModel,
    effort: effort,
    onEffort: onEffort,
    onUsual: onUsual,
  ),
);

/// Shows all of [menu], the models of one account.
Future<void> showModelList(
  BuildContext context, {
  required String title,
  required ModelMenu menu,
  required String? modelId,
  required ValueChanged<ModelOption> onModel,
  String? provider,
}) => showFcSheet(
  context,
  title: title,
  initial: 0.8,
  builder: (context) => ModelBrowser(
    menu: menu,
    modelId: modelId ?? '',
    provider: provider,
    isList: true,
    onModel: (model) async {
      if (!await agreesTo(context, model) || !context.mounted) return;
      onModel(model);
      _close(context);
    },
  ),
);

/// Closes the sheet as a whole, also from a list behind the first view.
void _close(BuildContext context) => Navigator.pop(context);

class _ModelSheet extends ConsumerStatefulWidget {
  const _ModelSheet({
    required this.machine,
    required this.modelId,
    required this.provider,
    required this.agentId,
    required this.asksAgain,
    required this.machineAsks,
    required this.onModel,
    required this.effort,
    required this.onEffort,
    required this.onUsual,
  });

  final Machine machine;
  final String? modelId;
  final String? provider;
  final String? agentId;
  final bool asksAgain;
  final bool machineAsks;
  final ValueChanged<ModelOption> onModel;
  final String? effort;
  final ValueChanged<String>? onEffort;
  final VoidCallback? onUsual;

  @override
  ConsumerState<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends ConsumerState<_ModelSheet> {
  late final _recent = RecentModels(
    ref.read(preferencesProvider),
    widget.machine.id,
  );

  @override
  void initState() {
    super.initState();
    // Offline there is the list of last time.
    LiveLists.of(widget.machine)
        .refresh(
          agentId: widget.agentId,
          now: ref.read(nowProvider)(),
          isOnline: ref.read(serverWatchProvider).condition.value.isOnline,
          force: widget.asksAgain,
        )
        .ignore();
  }

  Future<void> _choose(ModelMenu menu, ModelOption model) async {
    final before = widget.modelId == null
        ? menu.usual
        : menu.find(widget.modelId, provider: widget.provider);
    // The usual one can be chosen, so that it stays when the usual one changes.
    final isSame =
        widget.modelId != null &&
        model.id == before?.id &&
        model.provider == before?.provider;
    if (!isSame) {
      final isAgreed = widget.machineAsks || await agreesTo(context, model);
      if (!isAgreed || !mounted) return;
      _recent.add(model, before: before);
      widget.onModel(model);
    }
    _close(context);
  }

  /// The level to show. Null when nobody has chosen one.
  String? get _effort {
    if (widget.effort case final chosen? when chosen.isNotEmpty) return chosen;
    // Other machines use medium then, and say so when it is another one.
    if (widget.machine.kind != MachineKind.phone) return 'medium';
    // A chat without a message does not know yet what its agent has.
    final agents = ref.read(thisPhoneProvider).agents.all.value;
    final wanted = agents
        .where((agent) => agent.id == widget.agentId)
        .firstOrNull
        ?.effort;
    if (wanted == null) return null;
    final menu = widget.machine.models.menu.value;
    final model = menu.find(
      widget.modelId ?? menu.defaultId,
      provider: widget.modelId == null ? menu.defaultProvider : widget.provider,
    );
    return (nearestEffort(wanted, effortsOf(model)) ?? wanted).name;
  }

  void _connect() {
    _close(context);
    context.cover(const AddAccountCover());
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final menu = widget.machine.models.menu.watch(context);
    final isPhone = widget.machine.kind == MachineKind.phone;
    if (menu.options.isEmpty) {
      return SingleChildScrollView(
        child: FcEmpty(
          icon: FcIcon.model,
          title: words.pickModelEmpty,
          action: isPhone ? words.pickModelAccounts : null,
          onAction: _connect,
        ),
      );
    }
    return ModelBrowser(
      menu: menu,
      modelId: widget.modelId,
      provider: widget.provider,
      recentIds: _recent.ids,
      effort: _effort,
      onEffort: widget.onEffort,
      onUsual: switch (widget.onUsual) {
        final onUsual? => () {
          onUsual();
          _close(context);
        },
        null => null,
      },
      onConnect: isPhone ? _connect : null,
      onModel: (model) => unawaited(_choose(menu, model)),
    );
  }
}
