import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../words/words.dart';
import 'ask_system.dart';
import 'may_tool.dart';
import 'missing_needs.dart';

/// Asks once for everything that is [missing] from what a routine may do, before
/// it is saved. The names of the tools the user allows, also none. Null when the
/// question was closed: then nothing was decided.
Future<Set<String>?> showNeedsSheet(
  BuildContext context,
  List<MissingNeed> missing, {
  required String agentName,
  required bool isNew,
}) => showFcSheet<Set<String>>(
  context,
  title: context.words.routinesNeedsTitle,
  scrolls: false,
  builder: (_) => _Needs(
    missing,
    agentName: agentName,
    isNew: isNew,
    // The sheet lies above the pages and cannot open one. What was written stays
    // below the settings.
    onOpen: (place) => context.cover(SettingsCover([place])),
  ),
);

class _Needs extends ConsumerStatefulWidget {
  const _Needs(
    this.missing, {
    required this.agentName,
    required this.isNew,
    required this.onOpen,
  });

  final List<MissingNeed> missing;
  final String agentName;
  final bool isNew;
  final ValueChanged<Spot> onOpen;

  @override
  ConsumerState<_Needs> createState() => _NeedsState();
}

class _NeedsState extends ConsumerState<_Needs> with Acting {
  late final Set<MissingNeed> _off = {
    for (final need in widget.missing)
      if (!need.isLikely) need,
  };

  bool _isRefused(MissingNeed need) => need.tools.any(
    (tool) => isRefusedBySystem(ref.read(phoneProvider), tool),
  );

  bool _isOn(MissingNeed need) =>
      need.lack == null && !_isRefused(need) && !_off.contains(need);

  Future<void> _allow() => act(() async {
    final phone = ref.read(phoneProvider);
    final wanted = widget.missing.where(_isOn).toList();
    var isWhole = true;
    for (final need in wanted) {
      for (final tool in need.tools) {
        if (await systemAllows(phone, tool)) continue;
        // The page for it in the settings has just opened. Nothing else can be
        // asked now, and the next tap looks whether it was turned on there.
        if (phone.switchOf(tool.ability!) != null) return;
        isWhole = false;
        // Or the next tap would ask for the same again.
        if (!_isRefused(need)) _off.add(need);
      }
    }
    // Otherwise the row says why it is off, and the user decides what now.
    if (!mounted || !isWhole) return;
    Navigator.pop(context, {
      for (final need in wanted)
        for (final tool in need.tools) tool.name,
    });
  });

  @override
  Widget build(BuildContext context) => StreamBuilder(
    // The user may come back from the settings of the phone.
    stream: ref.watch(phoneProvider).changes,
    builder: (context, _) => _content(context),
  );

  Widget _content(BuildContext context) {
    final words = context.words;
    final margin = FcWidth.of(context).margin;
    final canAllow = widget.missing.any(_isOn);
    final rows = SingleChildScrollView(
      primary: false,
      child: FcSection(
        footer: words.routinesNeedsText,
        children: [for (final need in widget.missing) ..._rows(words, need)],
      ),
    );
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(child: rows),
          Padding(
            padding: EdgeInsets.fromLTRB(
              margin,
              FcSpace.x4,
              margin,
              FcSpace.x4,
            ),
            child: ButtonRow(
              children: [
                FcButton(
                  label: widget.isNew
                      ? words.routinesNeedsAddWithout
                      : words.routinesNeedsSaveWithout,
                  kind: FcButtonKind.secondary,
                  expand: true,
                  onPressed: isBusy()
                      ? null
                      : () => Navigator.pop(context, const <String>{}),
                ),
                FcButton(
                  label: widget.isNew
                      ? words.routinesNeedsAdd
                      : words.routinesNeedsSave,
                  expand: true,
                  busy: isBusy(),
                  onPressed: canAllow ? () => unawaited(_allow()) : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Iterable<Widget> _rows(Words words, MissingNeed need) {
    final isRefused = _isRefused(need);
    final text = [
      need.about,
      if (isRefused || need.lack != null)
        ?words.mayObstacle(
          need.tools.first,
          widget.agentName,
          isRefused: isRefused,
        ),
    ].join('\n');
    final place = switch (need.lack) {
      MayLack.mail => const EmailSpot(),
      MayLack.messenger => const ChannelsSpot(),
      _ => null,
    };
    return [
      if (need.lack != null)
        FcRow(
          icon: need.icon,
          title: need.title,
          subtitle: text,
          onTap: place == null
              ? null
              : () {
                  Navigator.pop(context);
                  widget.onOpen(place);
                },
        )
      else
        FcSwitchRow(
          icon: need.icon,
          title: need.title,
          subtitle: text,
          value: _isOn(need),
          onChanged: isBusy()
              ? null
              : isRefused
              // It can only be turned on there.
              ? (_) => unawaited(openPhoneSettings(context, ref))
              : (isOn) =>
                    setState(() => isOn ? _off.remove(need) : _off.add(need)),
        ),
      if (isRefused) const OpenSettingsRow(),
    ];
  }
}

Future<void> openPhoneSettings(BuildContext context, WidgetRef ref) =>
    attempt(context, ref.read(outsideProvider).openSystemSettings);

/// Leads to the settings of the phone, below something the user has refused
/// there.
class OpenSettingsRow extends ConsumerWidget {
  const OpenSettingsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => FcButtonRow(
    label: context.words.lendSettings,
    icon: FcIcon.settings,
    onPressed: () => unawaited(openPhoneSettings(context, ref)),
  );
}
