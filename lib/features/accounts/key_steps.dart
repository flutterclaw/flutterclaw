import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:fc_llm/fc_llm.dart' show bedrockRegionOf, isAwsRegion;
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
    this.region,
    super.key,
  });

  final ProviderView company;
  final TextEditingController controller;

  /// What is wrong with the text as it is typed.
  final String? problem;

  /// Why the company did not take it.
  final Refusal? refusal;
  final VoidCallback onSubmitted;

  /// The region of AWS, for a company that has one. Left empty, it stays the
  /// one the account has.
  final TextEditingController? region;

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
            if (company.id == 'anthropic')
              FcRow(
                icon: FcIcon.info,
                title: words.accountsClaudeCredits,
                subtitle: words.accountsClaudeCreditsText,
                onTap: () => unawaited(
                  attempt(
                    context,
                    () => ref.read(outsideProvider).browse(_claudeCredits),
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
            if (region != null) words.accountsRegionText,
            if (companyOf(company.id).isAws)
              words.accountsKeyAws
            else
              words.accountsKeyStays(company.name),
            if (company.isConfigured) words.accountsReplaces(company.name),
          ].join('\n'),
          children: [
            if (region case final region?)
              FcFieldRow(
                label: words.accountsRegionLabel,
                controller: region,
                hint: bedrockRegionOf(company.baseUrl),
                error: isGoodRegion(region) ? null : words.accountsRegionWrong,
                autocorrect: false,
                textInputAction: TextInputAction.next,
              ),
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

/// How the owner of a Claude plan gets the credits it includes. Apps of others
/// may not sign in with such a plan, so this is the way to use one here.
final Uri _claudeCredits = Uri.parse(
  'https://support.claude.com/en/articles/17154008',
);

/// What was typed as a region, or null when nothing was.
String? typedRegion(TextEditingController field) {
  final typed = field.text.trim().toLowerCase();
  return typed.isEmpty ? null : typed;
}

/// Whether what was typed can be a region, or nothing was.
bool isGoodRegion(TextEditingController field) =>
    isAwsRegion(typedRegion(field) ?? 'us-east-1');
