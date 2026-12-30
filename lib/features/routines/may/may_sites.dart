import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/loaded.dart';
import '../../../words/words.dart';
import 'may_tool.dart';

/// The part of the form that says on which websites a routine may use addresses
/// that its agent has put together itself, one by one: to read, and to send
/// something with the tools it may use. What it was refused lately
/// comes first. Not there as long as there is none.
class MaySites extends StatefulWidget {
  const MaySites({
    required this.may,
    required this.refused,
    required this.onChanged,
    super.key,
  });

  /// Everything that is allowed, of which only [siteIn] is of interest here.
  final Set<String> may;

  /// The sites that were refused in the last runs.
  final Future<Set<String>> Function() refused;
  final ValueChanged<Set<String>> onChanged;

  @override
  State<MaySites> createState() => _MaySitesState();
}

class _MaySitesState extends State<MaySites> {
  /// What has been here stays when it is switched off, so that no row jumps away
  /// under the finger.
  late final Set<String> _first = {
    for (final name in widget.may) ?siteIn(name),
  };

  @override
  Widget build(BuildContext context) => Loaded(
    load: widget.refused,
    waiting: const SizedBox.shrink(),
    builder: (context, refused, _) {
      final asked = refused.difference(_first);
      final sites = {...asked, ..._first};
      if (sites.isEmpty) return const SizedBox.shrink();
      final words = context.words;
      return FcSection(
        header: words.routinesSites,
        footer: words.routinesSitesMore,
        children: [
          for (final site in sites)
            FcSwitchRow(
              key: ValueKey(site),
              icon: FcIcon.web,
              title: words.revealed(site),
              subtitle: asked.contains(site)
                  ? words.routinesMayWasRefused
                  : null,
              value: widget.may.contains(nameOfSite(site)),
              onChanged: (may) => widget.onChanged(
                may
                    ? widget.may.union({nameOfSite(site)})
                    : widget.may.difference({nameOfSite(site)}),
              ),
            ),
        ],
      );
    },
  );
}
