import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart' show TextInputAction;
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/parts/guide_step.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'companies.dart';
import 'key_words.dart';

/// For somebody who has never seen a key: where to get one, what it costs, and
/// where to put it.
class KeySteps extends ConsumerWidget {
  const KeySteps({
    required this.company,
    required this.controller,
    required this.problem,
    required this.refusal,
    required this.onSubmitted,
    super.key,
  });

  final ProviderView company;
  final TextEditingController controller;

  /// What is wrong with the text as it is typed.
  final String? problem;

  /// Why the company did not take it.
  final Refusal? refusal;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final page = company.keyUrl;
    return Column(
      children: [
        GuideStep(
          number: 1,
          title: words.accountsGetKey(company.name),
          text: words.accountsGetKeyText,
          footer: words.companyCost(company.id, company.name),
          children: [
            if (page != null)
              FcRow(
                icon: FcIcon.link,
                title: words.accountsOpenCompany(company.name),
                subtitle: page.host,
                onTap: () => unawaited(
                  attempt(
                    context,
                    () => ref.read(outsideProvider).browse(page),
                  ),
                ),
              ),
          ],
        ),
        GuideStep(
          number: 2,
          title: words.accountsPasteKey,
          text: words.accountsPasteKeyText,
          footer: [
            if (companyOf(company.id).isAws)
              words.accountsKeyAws
            else
              words.accountsKeyStays(company.name),
            if (company.isConfigured) words.accountsReplaces(company.name),
          ].join('\n'),
          children: [
            FcFieldRow(
              label: words.accountsKeyLabel,
              controller: controller,
              hint: company.keyHint,
              error: refusal == null
                  ? problem
                  : [
                      refusal!.text,
                      if (refusal!.quote case final quote?)
                        words.accountsCompanySays(company.name, quote),
                    ].join('\n'),
              secret: true,
              pasteButton: true,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => onSubmitted(),
            ),
          ],
        ),
      ],
    );
  }
}
