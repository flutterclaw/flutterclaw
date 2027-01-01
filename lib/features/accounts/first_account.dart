import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/mark.dart';
import '../../app/parts/step_header.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'companies.dart';

/// The first step for somebody who has connected nothing yet: what this is for,
/// and a few ways, the easiest first. The whole list is one tap further.
class FirstAccount extends StatelessWidget {
  const FirstAccount({
    required this.easiest,
    required this.others,
    this.builtIn,
    this.downloaded,
    required this.onChosen,
    required this.onAll,
    required this.onClose,
    super.key,
  });

  final ProviderView? easiest;
  final List<ProviderView> others;

  /// The AI of the phone itself, if it has one.
  final ProviderView? builtIn;

  /// The models it can download. Their entry then stands for both.
  final ProviderView? downloaded;
  final ValueChanged<String> onChosen;

  /// Shows all of them.
  final VoidCallback onAll;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    Widget group(String? header, List<Widget> rows) => SliverToBoxAdapter(
      child: FcSection(header: header, children: rows),
    );
    Widget row(ProviderView company) => FcRow(
      leading: Mark.provider(company.id, name: company.name),
      title: signInNameOf(company),
      subtitle: words.companyInShort(company),
      onTap: () => onChosen(company.id),
    );
    return FcPage(
      title: '',
      grouped: true,
      leading: FcBarItem(
        id: 'close',
        label: words.appClose,
        icon: FcIcon.close,
        onPressed: onClose,
      ),
      slivers: [
        SliverToBoxAdapter(
          child: StepHeader(
            name: words.accountsFirstTitle,
            art: const AgentOrb(
              hue: AgentHue.wing,
              size: FcSpace.x12 + FcSpace.x6,
            ),
            title: words.accountsFirstTitle,
            text: words.accountsFirstText,
          ),
        ),
        if (easiest case final company?)
          group(words.accountsEasiest, [row(company)]),
        if (builtIn case final own?)
          group(words.accountsOnThisPhone, [
            if (downloaded case final open?)
              FcRow(
                leading: Mark.provider(open.id, name: open.name),
                title: open.name,
                subtitle: words.onPhoneSummary(own, open),
                onTap: () => onChosen(open.id),
              )
            else
              row(own),
          ]),
        if (others.isNotEmpty)
          group(words.accountsOtherChoices, [
            for (final one in others) row(one),
          ]),
        group(null, [
          FcRow(
            title: words.accountsAllProviders,
            subtitle: words.accountsAllProvidersText,
            onTap: onAll,
          ),
        ]),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
